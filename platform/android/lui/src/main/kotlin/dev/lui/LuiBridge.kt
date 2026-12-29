package dev.lui

import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.ceil
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put

internal fun luiVirtualHostCode(host: Int, version: () -> Int): Int {
    if (host != 4) return host
    val supported = try { version() == 1 } catch (_: UnsatisfiedLinkError) { false }
    return if (supported) host or 0x100 else host
}

/** A call the OCaml runtime refused, as reported by `lui_ocaml_last_error`. */
data class LuiRuntimeFailure(
    val bridge: String,
    val phase: String,
    val node: Long?,
    val message: String,
) {
    companion object {
        fun parse(json: String): LuiRuntimeFailure? = try {
            val fields = Json.parseToJsonElement(json).jsonObject
            LuiRuntimeFailure(
                bridge = fields["bridge"]?.jsonPrimitive?.content.orEmpty(),
                phase = fields["phase"]?.jsonPrimitive?.content.orEmpty(),
                node = fields["node"]?.jsonPrimitive?.longOrNull,
                message = fields["message"]?.jsonPrimitive?.content.orEmpty(),
            )
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    override fun toString(): String =
        "$bridge $phase failed${node?.let { " at node $it" }.orEmpty()}: $message"
}

/**
 * JNI bridge to the OCaml LUI runtime, porting the semantics of
 * `platform/bridge/lui_ocaml_bridge.c` for Android.
 *
 * Threading contract (mirrors the C header's lock discipline): after
 * [start], the OCaml runtime lock is NOT held between calls, so all
 * `native*` exports must be invoked on an OCaml-registered thread. This
 * object owns a dedicated [HandlerThread] (`lui-ocaml`) that runs
 * [nativeStart] once; every event method then enqueues on that thread so
 * ordering is preserved and callers never touch the runtime lock.
 *
 * Patch delivery: the OCaml callbacks return the pending patch batch as a
 * JSON string while the domain lock is held; [dispatchPatch] copies it
 * into the JVM and posts to the main thread — it must not call back into
 * native exports from inside that callback.
 */
object LuiBridge {
    /** platform_code for `operating_system` in components_bridge.ml. */
    const val PLATFORM_ANDROID: Int = 3

    /** host_code for KotlinHost in components_bridge.ml. */
    const val HOST_KOTLIN: Int = 4

    fun interface PatchSink {
        fun onPatch(batch: LuiPatchBatch, snapshot: Boolean): Boolean
    }

    fun interface FailureListener {
        fun onFailure(failure: LuiRuntimeFailure)
    }

    /**
     * Notified on the main thread when OCaml throws during a call. The
     * bridge has already discarded that call's patches and requested a
     * snapshot, so the listener only has to surface the failure.
     */
    @Volatile
    var failureListener: FailureListener? = null

    private val ocamlThread = HandlerThread("lui-ocaml").apply { start() }
    private val ocamlHandler = Handler(ocamlThread.looper)
    private val mainHandler = Handler(Looper.getMainLooper())

    // Single-threaded so batches stay ordered: each JSON payload decodes
    // off the main thread, then the decoded batch is posted to the main
    // handler in the order it arrived.
    private val patchParser = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "lui-patch-parse").apply { isDaemon = true }
    }

    @Volatile
    private var patchSink: PatchSink? = null

    @Volatile
    private var started = false
    private val session = AtomicLong()
    private var nativeLoaded = false
    @Volatile
    private var awaitingSnapshot = false
    // Read and written only by the OCaml handler thread.
    private var emittingSnapshot = false
    private val clockWake = Any()

    /**
     * Called from JNI while the OCaml domain lock is held. Only copies the
     * string into the JVM and enqueues it for decoding — never call back
     * into native exports from here. Parse runs on the `lui-patch-parse`
     * thread; the decoded batch is applied on the main thread.
     */
    @JvmStatic
    @Suppress("unused")
    private fun dispatchPatch(json: ByteArray) {
        val sink = patchSink ?: return
        val token = session.get()
        val snapshot = emittingSnapshot
        val text = json.toString(Charsets.UTF_8)
        patchParser.execute {
            // LuiPatchBatch.parse is pure; decode here so the main thread
            // only pays for tree.apply + publish. A decode failure reads
            // as a rejection and takes the same resync path.
            val batch = try {
                LuiPatchBatch.parse(text)
            } catch (_: LuiBackendException) {
                null
            }
            mainHandler.post {
                if (!started || session.get() != token || patchSink !== sink) return@post
                if (awaitingSnapshot && !snapshot) return@post
                if (batch != null && sink.onPatch(batch, snapshot)) {
                    if (snapshot) awaitingSnapshot = false
                } else {
                    check(!snapshot) {
                        "LUI host rejected the authoritative runtime snapshot"
                    }
                    awaitingSnapshot = true
                    ocamlHandler.post {
                        if (session.get() != token) return@post
                        emittingSnapshot = true
                        try {
                            check(nativeResync() == 1) { "LUI runtime snapshot failed" }
                        } finally {
                            emittingSnapshot = false
                        }
                    }
                }
            }
        }
    }

    /** Start a session with a retained backend that can apply both deltas and snapshots. */
    fun start(libraryName: String, hostCode: Int = HOST_KOTLIN, backend: LuiBackend): Boolean =
        start(libraryName, hostCode, PatchSink { batch, snapshot ->
            val accepted = if (snapshot) backend.applySnapshot(batch) else backend.applyBatch(batch)
            if (!accepted) android.util.Log.e("LuiBridge", "Rejected ${if (snapshot) "snapshot" else "batch"}: ${backend.lastError}")
            accepted
        })

    /** Start an ordered runtime session and retire any previous receiver. */
    @Synchronized
    fun start(libraryName: String, hostCode: Int = HOST_KOTLIN, sink: PatchSink): Boolean {
        if (started) stop()
        val token = session.incrementAndGet()
        awaitingSnapshot = false
        patchSink = sink
        try {
            System.loadLibrary(libraryName)
            nativeLoaded = true
            val accepted = dispatchOnRuntime(30) {
                val running = nativeStart(PLATFORM_ANDROID, luiVirtualHostCode(hostCode, ::nativeVirtualRowsVersion)) == 1
                if (running) scheduleClock(token) else takeFailure()?.let { report(null, it) }
                running
            }
            started = accepted
            return accepted
        } finally {
            if (!started && session.get() == token) {
                patchSink = null
                session.incrementAndGet()
                if (nativeLoaded) ocamlHandler.post { nativeStop() }
            }
        }
    }

    private fun <T> dispatchOnRuntime(timeoutSeconds: Long, call: () -> T): T {
        val result = AtomicReference<Result<T>>()
        val latch = CountDownLatch(1)
        ocamlHandler.post {
            try { result.set(runCatching(call)) } finally { latch.countDown() }
        }
        check(latch.await(timeoutSeconds, TimeUnit.SECONDS)) { "LuiBridge call timed out" }
        return result.get().getOrThrow()
    }

    private fun dispatch(call: () -> Int) {
        check(started) { "LuiBridge.start() has not been called" }
        val token = session.get()
        ocamlHandler.post {
            if (started && session.get() == token) {
                if (call() != 1) recoverFromRefusal(token)
                scheduleClock(token)
            }
        }
    }

    // OCaml thread only. JNI argument validation also returns 0 but leaves
    // no diagnostic and no partial patches, so only a reported exception
    // needs a snapshot.
    private fun recoverFromRefusal(token: Long): LuiRuntimeFailure? {
        val failure = takeFailure() ?: return null
        report(token, failure)
        awaitingSnapshot = true
        emittingSnapshot = true
        try {
            check(nativeResync() == 1) { "LUI runtime snapshot failed" }
        } finally {
            emittingSnapshot = false
        }
        return failure
    }

    private fun takeFailure(): LuiRuntimeFailure? {
        val json = nativeLastError()?.toString(Charsets.UTF_8) ?: return null
        return LuiRuntimeFailure.parse(json)
            ?: LuiRuntimeFailure(bridge = "", phase = "unknown", node = null, message = json)
    }

    // A null token is a failed start, whose session is retired before the
    // listener runs.
    private fun report(token: Long?, failure: LuiRuntimeFailure) {
        android.util.Log.e("LuiBridge", failure.toString())
        val listener = failureListener ?: return
        mainHandler.post { if (token == null || session.get() == token) listener.onFailure(failure) }
    }

    /**
     * Arms one OCaml-thread wakeup for the application clock's next
     * deadline. Runs after every call, since any call may schedule, cancel,
     * pause or fire timers.
     */
    private fun scheduleClock(token: Long) {
        ocamlHandler.removeCallbacksAndMessages(clockWake)
        val delay = nativeClockNextDelay()
        if (delay < 0) return
        ocamlHandler.postAtTime({
            if (session.get() == token) {
                if (nativeClockTick(SystemClock.uptimeMillis().toDouble()) != 1) recoverFromRefusal(token)
                scheduleClock(token)
            }
        }, clockWake, SystemClock.uptimeMillis() + ceil(delay).toLong())
    }

    private fun <T> dispatchBlocking(call: () -> T): T {
        check(started) { "LuiBridge.start() has not been called" }
        val token = session.get()
        return dispatchOnRuntime(10) {
            check(started && session.get() == token) { "LuiBridge session was retired" }
            call()
        }
    }

    private fun utf8(text: String): ByteArray = text.toByteArray(Charsets.UTF_8)

    fun appear(node: Long) = dispatch { nativeAppear(node) }

    fun environmentChanged(node: Long, width: Double, dark: Boolean) = dispatch {
        nativeEnvironmentChanged(node, width, dark)
    }

    fun frameChanged(node: Long, x: Double, y: Double, width: Double, height: Double) = dispatch {
        nativeFrameChanged(node, x, y, width, height)
    }

    fun press(node: Long) = dispatch { nativePress(node) }

    fun pressModifiers(node: Long, modifiers: Int) = dispatch {
        nativePressEx(node, modifiers)
    }

    fun longPress(node: Long) = dispatch { nativeLongPress(node) }

    fun textChanged(node: Long, text: String) = dispatch {
        nativeTextChanged(node, utf8(text))
    }

    fun submit(node: Long) = dispatch { nativeSubmit(node) }

    fun dismiss(node: Long) = dispatch { nativeDismiss(node) }

    fun picked(node: Long, payload: String) = dispatch {
        nativePicked(node, utf8(payload))
    }

    fun doublePress(node: Long) = dispatch { nativeDoublePress(node) }

    fun toggleChanged(node: Long, checked: Boolean) = dispatch {
        nativeToggleChanged(node, if (checked) 1 else 0)
    }

    fun radioChanged(node: Long) = dispatch { nativeRadioChanged(node) }

    fun sliderChanged(node: Long, fraction: Double) = dispatch {
        nativeSliderChanged(node, fraction)
    }

    fun pressDetail(node: Long, detail: LuiPointerDetail) = dispatch {
        nativePressDetail(
            node, detail.x, detail.y,
            detail.modifiers, detail.button, utf8(detail.targetClass),
        )
    }

    fun pointerDown(node: Long, detail: LuiPointerDetail) = dispatch {
        nativePointerDown(
            node, detail.x, detail.y,
            detail.modifiers, detail.button, utf8(detail.targetClass),
        )
    }

    fun pointerUp(node: Long, detail: LuiPointerDetail) = dispatch {
        nativePointerUp(
            node, detail.x, detail.y,
            detail.modifiers, detail.button, utf8(detail.targetClass),
        )
    }

    fun pointerEnter(node: Long) = dispatch { nativePointerEnter(node) }

    fun pointerLeave(node: Long) = dispatch { nativePointerLeave(node) }

    fun contextMenuPress(node: Long, detail: LuiPointerDetail) = dispatch {
        nativeContextMenuPress(
            node, detail.x, detail.y,
            detail.modifiers, detail.button, utf8(detail.targetClass),
        )
    }

    fun extensionEvent(
        node: Long,
        identifier: String,
        name: String,
        jsonValues: String,
    ) = dispatch {
        nativeExtensionEvent(node, utf8(identifier), utf8(name), utf8(jsonValues))
    }

    fun visibleRange(node: Long, first: Long, last: Long) = dispatch {
        nativeVisibleRange(node, first, last)
    }

    fun virtualWindow(node: Long, generation: Long, first: Long, last: Long, pinnedRows: List<Long>) {
        val pins = pinnedRows.toLongArray()
        dispatch { nativeVirtualWindow(node, generation, first, last, pins) }
    }

    fun scrollCompleted(node: Long, token: Long, outcome: String) = dispatch {
        nativeScrollCompleted(node, token, utf8(outcome))
    }

    fun load(node: Long) = dispatch { nativeLoad(node) }

    /** Moves the application clock forward by [ms], firing due timers even while paused. */
    fun advanceClock(ms: Double) = dispatch { nativeClockAdvance(ms) }

    /** Stops or restarts host time; a paused clock moves only through [advanceClock]. */
    fun setClockPaused(paused: Boolean) = dispatch { nativeClockSetPaused(if (paused) 1 else 0) }

    @Synchronized
    fun stop() {
        val active = started
        started = false
        patchSink = null
        awaitingSnapshot = false
        session.incrementAndGet()
        ocamlHandler.removeCallbacksAndMessages(clockWake)
        if (active && nativeLoaded) ocamlHandler.post { nativeStop() }
    }

    /**
     * Answers one lui-agent request (a JSON object such as
     * `{"op":"press","selector":"text:Save"}`) with the shared OCaml agent's
     * reply object; see tooling/lui_agent.mjs. An action's patches are queued
     * for the sink before the reply returns. A request OCaml refuses is
     * reported and resynced like a refused event and answered with
     * `{"ok":false,"refused":true,...}`. Blocks the caller until the OCaml
     * thread answers, so the patches apply only after the caller returns
     * when it is the main thread.
     */
    fun agent(request: String): String = dispatchBlocking {
        val token = session.get()
        val reply = nativeAgent(utf8(request))?.toString(Charsets.UTF_8)
            ?: agentRefusal(recoverFromRefusal(token))
        scheduleClock(token)
        reply
    }

    private fun agentRefusal(failure: LuiRuntimeFailure?): String = buildJsonObject {
        put("ok", false)
        if (failure == null) {
            put("error", "the OCaml runtime rejected the agent request")
        } else {
            put("refused", true)
            put("error", failure.message)
            put("diagnostic", buildJsonObject {
                put("bridge", failure.bridge)
                put("phase", failure.phase)
                failure.node?.let { put("node", it) }
                put("message", failure.message)
                put("recovery", "resync")
            })
        }
    }.toString()

    /** Root node id of the running app, or -1 when unavailable. */
    fun rootNode(): Long = dispatchBlocking { nativeRootNode() }

    // ------------------------------------------------------------------
    // JNI exports — see src/main/cpp/lui_jni_bridge.c. Always invoked on
    // the `lui-ocaml` thread via the dispatch helpers above.
    // ------------------------------------------------------------------

    private external fun nativeStart(platformCode: Int, hostCode: Int): Int

    private external fun nativeVirtualRowsVersion(): Int

    private external fun nativeVirtualWindow(node: Long, generation: Long, first: Long, last: Long, pins: LongArray): Int

    private external fun nativeAppear(node: Long): Int

    private external fun nativeEnvironmentChanged(node: Long, width: Double, dark: Boolean): Int

    private external fun nativeFrameChanged(
        node: Long,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
    ): Int

    private external fun nativePress(node: Long): Int

    private external fun nativeLongPress(node: Long): Int

    private external fun nativePressEx(node: Long, modifiers: Int): Int

    private external fun nativeTextChanged(node: Long, text: ByteArray): Int

    private external fun nativeSubmit(node: Long): Int

    private external fun nativeDismiss(node: Long): Int

    private external fun nativePicked(node: Long, payload: ByteArray): Int

    private external fun nativeDoublePress(node: Long): Int

    private external fun nativeToggleChanged(node: Long, checked: Int): Int

    private external fun nativeRadioChanged(node: Long): Int

    private external fun nativeSliderChanged(node: Long, fraction: Double): Int

    private external fun nativePressDetail(
        node: Long,
        x: Double,
        y: Double,
        modifiers: Int,
        button: Int,
        targetClass: ByteArray,
    ): Int

    private external fun nativePointerDown(
        node: Long,
        x: Double,
        y: Double,
        modifiers: Int,
        button: Int,
        targetClass: ByteArray,
    ): Int

    private external fun nativePointerUp(
        node: Long,
        x: Double,
        y: Double,
        modifiers: Int,
        button: Int,
        targetClass: ByteArray,
    ): Int

    private external fun nativePointerEnter(node: Long): Int

    private external fun nativePointerLeave(node: Long): Int

    private external fun nativeContextMenuPress(
        node: Long,
        x: Double,
        y: Double,
        modifiers: Int,
        button: Int,
        targetClass: ByteArray,
    ): Int

    private external fun nativeExtensionEvent(
        node: Long,
        identifier: ByteArray,
        name: ByteArray,
        jsonValues: ByteArray,
    ): Int

    private external fun nativeVisibleRange(node: Long, first: Long, last: Long): Int

    private external fun nativeScrollCompleted(
        node: Long,
        token: Long,
        outcome: ByteArray,
    ): Int

    private external fun nativeLoad(node: Long): Int

    private external fun nativeStop(): Int

    private external fun nativeResync(): Int

    private external fun nativeLastError(): ByteArray?

    private external fun nativeAgent(request: ByteArray): ByteArray?

    private external fun nativeRootNode(): Long

    private external fun nativeClockTick(nowMs: Double): Int

    private external fun nativeClockAdvance(ms: Double): Int

    private external fun nativeClockSetPaused(paused: Int): Int

    private external fun nativeClockNextDelay(): Double
}

/**
 * Maps a [LuiEvent] onto the [LuiBridge] JNI calls — the default event
 * sink for a [LuiBackend] wired to the OCaml runtime.
 */
fun LuiEvent.dispatchToBridge() {
    val bridge = LuiBridge
    when (this) {
        is LuiEvent.Press -> bridge.press(node)
        is LuiEvent.LongPress -> bridge.longPress(node)
        is LuiEvent.TextChanged -> bridge.textChanged(node, text)
        is LuiEvent.Submit -> bridge.submit(node)
        is LuiEvent.ToggleChanged -> bridge.toggleChanged(node, checked)
        is LuiEvent.Change -> bridge.radioChanged(node)
        is LuiEvent.ValueChanged -> bridge.sliderChanged(node, value)
        is LuiEvent.Dismiss -> bridge.dismiss(node)
        is LuiEvent.DoublePress -> bridge.doublePress(node)
        is LuiEvent.Appear -> bridge.appear(node)
        is LuiEvent.EnvironmentChanged -> bridge.environmentChanged(node, width, dark)
        is LuiEvent.FrameChanged -> bridge.frameChanged(node, x, y, width, height)
        is LuiEvent.Picked -> bridge.picked(node, payload)
        is LuiEvent.PressDetail -> bridge.pressDetail(node, detail)
        is LuiEvent.PointerDown -> bridge.pointerDown(node, detail)
        is LuiEvent.PointerUp -> bridge.pointerUp(node, detail)
        is LuiEvent.PointerEnter -> bridge.pointerEnter(node)
        is LuiEvent.PointerLeave -> bridge.pointerLeave(node)
        is LuiEvent.ContextMenuPress -> bridge.contextMenuPress(node, detail)
        is LuiEvent.Extension -> bridge.extensionEvent(
            node, identifier, name,
            values.entries.joinToString(
                prefix = "{", postfix = "}",
                separator = ",",
            ) { (key, value) ->
                "${kotlinx.serialization.json.JsonPrimitive(key)}:${luiScalarLiteral(value)}"
            },
        )
        is LuiEvent.PressModifiers -> bridge.pressModifiers(node, modifiers)
        is LuiEvent.ScrollCompleted -> bridge.scrollCompleted(node, token, outcome)
        is LuiEvent.VisibleRange -> bridge.visibleRange(node, first, last)
        is LuiEvent.VirtualWindow -> bridge.virtualWindow(node, generation, first, last, pinnedRows)
        is LuiEvent.Load -> bridge.load(node)
    }
}

/** Serializes one extension-event scalar (String/Number/Boolean/null) to
 * its JSON literal. */
private fun luiScalarLiteral(value: Any?): String = when (value) {
    null -> "null"
    is String -> kotlinx.serialization.json.JsonPrimitive(value).toString()
    is Number -> value.toString()
    is Boolean -> value.toString()
    else -> "null"
}
