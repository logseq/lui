package dev.lui

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull

class LuiBackendException(message: String) : Exception(message)


/** Typed vector paint command decoded from the canonical structured wire payload. */
sealed class LuiPaintCommand {
    data class MoveTo(val x: Double, val y: Double) : LuiPaintCommand()
    data class LineTo(val x: Double, val y: Double) : LuiPaintCommand()
    data class CubicTo(
        val x1: Double, val y1: Double,
        val x2: Double, val y2: Double,
        val x: Double, val y: Double,
    ) : LuiPaintCommand()
    object Close : LuiPaintCommand()

    val finite: Boolean
        get() = when (this) {
            is MoveTo -> x.isFinite() && y.isFinite()
            is LineTo -> x.isFinite() && y.isFinite()
            is CubicTo -> listOf(x1, y1, x2, y2, x, y).all { it.isFinite() }
            Close -> true
        }
}

sealed class LuiPaintOperation {
    abstract val commands: List<LuiPaintCommand>
    abstract val color: String

    data class StrokePath(
        override val commands: List<LuiPaintCommand>,
        override val color: String,
        val width: Double,
        val cap: String,
        val join: String,
    ) : LuiPaintOperation()

    data class FillPath(
        override val commands: List<LuiPaintCommand>,
        override val color: String,
    ) : LuiPaintOperation()

    val valid: Boolean
        get() = color.isNotBlank() && commands.all { it.finite } && when (this) {
            is StrokePath -> width.isFinite() && width > 0.0 &&
                cap in setOf("butt", "round", "square") &&
                join in setOf("miter", "round", "bevel")
            is FillPath -> true
        }

    companion object {
        private fun number(obj: JsonObject, key: String): Double =
            obj[key]?.jsonPrimitive?.doubleOrNull
                ?: throw LuiBackendException("missing or invalid paint number '$key'")

        private fun string(obj: JsonObject, key: String): String =
            obj[key]?.jsonPrimitive?.takeIf { it.isString }?.content
                ?: throw LuiBackendException("missing or invalid paint string '$key'")

        private fun commandOf(element: JsonElement): LuiPaintCommand {
            val obj = element as? JsonObject
                ?: throw LuiBackendException("paint command must be an object")
            return when (string(obj, "op")) {
                "move-to" -> LuiPaintCommand.MoveTo(number(obj, "x"), number(obj, "y"))
                "line-to" -> LuiPaintCommand.LineTo(number(obj, "x"), number(obj, "y"))
                "cubic-to" -> LuiPaintCommand.CubicTo(
                    number(obj, "x1"), number(obj, "y1"),
                    number(obj, "x2"), number(obj, "y2"),
                    number(obj, "x"), number(obj, "y"),
                )
                "close" -> LuiPaintCommand.Close
                else -> throw LuiBackendException("unknown paint path command")
            }
        }

        fun listOf(element: JsonElement): List<LuiPaintOperation> {
            val array = element as? JsonArray
                ?: throw LuiBackendException("paint operations must be an array")
            return array.map { operationElement ->
                val obj = operationElement as? JsonObject
                    ?: throw LuiBackendException("paint operation must be an object")
                val commands = (obj["commands"] as? JsonArray)
                    ?: throw LuiBackendException("paint operation is missing commands")
                val decodedCommands = commands.map(::commandOf)
                when (string(obj, "op")) {
                    "stroke-path" -> StrokePath(
                        decodedCommands,
                        string(obj, "color"),
                        number(obj, "width"),
                        string(obj, "cap"),
                        string(obj, "join"),
                    )
                    "fill-path" -> FillPath(decodedCommands, string(obj, "color"))
                    else -> throw LuiBackendException("unknown paint operation")
                }
            }
        }
    }
}

/** Wire-level property value, mirroring OCaml `wire_value`. */
sealed class LuiWireValue {
    data class Str(val value: String) : LuiWireValue()
    data class Bool(val value: Boolean) : LuiWireValue()
    data class IntValue(val value: Long) : LuiWireValue() {
        constructor(value: Int) : this(value.toLong())
    }
    data class DoubleValue(val value: Double) : LuiWireValue()
    data class PaintOps(val operations: List<LuiPaintOperation>) : LuiWireValue()

    val stringValue: String? get() = (this as? Str)?.value
    val boolValue: Boolean? get() = (this as? Bool)?.value
    val intValue: Int? get() = (this as? IntValue)?.value?.let {
        if (it < Int.MIN_VALUE || it > Int.MAX_VALUE) {
            throw LuiBackendException("integer exceeds platform index or dimension range")
        }
        it.toInt()
    }
    val doubleValue: Double?
        get() = when (this) {
            is DoubleValue -> value
            is IntValue -> value.toDouble()
            else -> null
        }
    val numberValue: Double?
        get() = when (this) {
            is DoubleValue -> value
            is IntValue -> value.toDouble()
            else -> null
        }

    internal fun normalized(property: String): LuiWireValue = when (property) {
        "width", "height", "min-width", "max-width", "min-height", "max-height",
        "gap", "padding", "padding-horizontal", "padding-vertical", "padding-top",
        "padding-right", "padding-bottom", "padding-left", "border-width",
        "corner-radius", "tooltip-delay", "duration", "resize-duration" ->
            if (this is IntValue) IntValue(value.coerceAtLeast(0)) else this
        "opacity", "label-opacity", "hover-opacity", "pressed-opacity", "disabled-opacity",
        "icon-opacity", "hover-icon-opacity", "pressed-icon-opacity" -> {
            val number = numberValue
            if (number == null) this else if (number.isFinite()) DoubleValue(number.coerceIn(0.0, 1.0))
            else {
                System.err.println("LUI numeric normalization: property=$property reason=non-finite fallback=1")
                DoubleValue(1.0)
            }
        }
        else -> this
    }

    /** JSON literal form, for extension-event payloads. */
    fun toJsonLiteral(): String = when (this) {
        is Str -> JsonPrimitive(value).toString()
        is Bool -> value.toString()
        is IntValue -> value.toString()
        is DoubleValue -> value.toString()
        is PaintOps -> throw LuiBackendException("paint operations are not extension values")
    }

    /** Platform-neutral scalar form (String/Int/Double/Boolean). */
    val scalarValue: Any
        get() = when (this) {
            is Str -> value
            is Bool -> value
            is IntValue -> value
            is DoubleValue -> value
            is PaintOps -> throw LuiBackendException("paint operations are not scalar extension values")
        }

    companion object {
        fun of(element: JsonElement): LuiWireValue {
            if (element is JsonArray) return PaintOps(LuiPaintOperation.listOf(element))
            val primitive = element.jsonPrimitive
            if (primitive.isString) return Str(primitive.content)
            primitive.booleanOrNull?.let { return Bool(it) }
            primitive.longOrNull?.let { return IntValue(it) }
            primitive.doubleOrNull?.let { return DoubleValue(it) }
            throw LuiBackendException("unsupported wire value")
        }

        fun toJson(value: LuiWireValue): Any = when (value) {
            is Str -> value.value
            is Bool -> value.value
            is IntValue -> value.value
            is DoubleValue -> value.value
            is PaintOps -> throw LuiBackendException("paint operations are not extension values")
        }
    }
}

sealed class LuiPatchOp {
    data class CreateNode(val id: Long, val kind: LuiNodeKind) : LuiPatchOp()
    data class CreateExtension(val id: Long, val identifier: String, val fingerprint: String) : LuiPatchOp()
    data class DropNode(val id: Long) : LuiPatchOp()
    /** Unmounts a whole retained subtree: the root is unlinked from
        whatever parent still records it and every descendant is dropped
        — handlers and registry entries die with the node recursively. */
    data class DetachSubtree(val id: Long) : LuiPatchOp()
    data class SetProp(val id: Long, val property: String, val value: LuiWireValue) : LuiPatchOp()
    data class RemoveProp(val id: Long, val property: String) : LuiPatchOp()
    data class SetExtensionProp(val id: Long, val property: String, val value: LuiWireValue) : LuiPatchOp()
    data class RemoveExtensionProp(val id: Long, val property: String) : LuiPatchOp()
    data class InsertChild(val parent: Long, val child: Long, val index: Int) : LuiPatchOp()
    data class RemoveChild(val parent: Long, val child: Long) : LuiPatchOp()
    data class MoveChild(val parent: Long, val child: Long, val index: Int) : LuiPatchOp()

    companion object {
        private fun requiredInt(obj: JsonObject, key: String): Int =
            obj[key]?.jsonPrimitive?.intOrNull
                ?: throw LuiBackendException("missing or invalid '$key'")

        private fun requiredLong(obj: JsonObject, key: String): Long =
            obj[key]?.jsonPrimitive?.longOrNull
                ?: throw LuiBackendException("missing or invalid '$key'")

        private fun requiredString(obj: JsonObject, key: String): String =
            obj[key]?.jsonPrimitive?.takeIf { it.isString }?.content
                ?: throw LuiBackendException("missing or invalid '$key'")

        fun of(element: JsonElement): LuiPatchOp {
            val obj = element as? JsonObject
                ?: throw LuiBackendException("operation must be an object")
            return when (val op = obj["op"]?.jsonPrimitive?.content) {
                "create-node" -> CreateNode(
                    id = requiredLong(obj, "id"),
                    kind = LuiNodeKind.fromWire(requiredString(obj, "kind"))
                        ?: throw LuiBackendException("unknown node kind"),
                )
                "create-extension" -> CreateExtension(
                    id = requiredLong(obj, "id"),
                    identifier = requiredString(obj, "identifier"),
                    fingerprint = requiredString(obj, "fingerprint"),
                )
                "drop-node" -> DropNode(id = requiredLong(obj, "id"))
                "detach-subtree" -> DetachSubtree(id = requiredLong(obj, "id"))
                "set-prop" -> SetProp(
                    id = requiredLong(obj, "id"),
                    property = requiredString(obj, "property"),
                    value = LuiWireValue.of(
                        obj["value"] ?: throw LuiBackendException("missing 'value'"),
                    ),
                )
                "remove-prop" -> RemoveProp(
                    id = requiredLong(obj, "id"),
                    property = requiredString(obj, "property"),
                )
                "set-extension-prop" -> SetExtensionProp(
                    id = requiredLong(obj, "id"),
                    property = requiredString(obj, "property"),
                    value = LuiWireValue.of(
                        obj["value"] ?: throw LuiBackendException("missing 'value'"),
                    ),
                )
                "remove-extension-prop" -> RemoveExtensionProp(
                    id = requiredLong(obj, "id"),
                    property = requiredString(obj, "property"),
                )
                "insert-child" -> InsertChild(
                    parent = requiredLong(obj, "parent"),
                    child = requiredLong(obj, "child"),
                    index = requiredInt(obj, "index"),
                )
                "remove-child" -> RemoveChild(
                    parent = requiredLong(obj, "parent"),
                    child = requiredLong(obj, "child"),
                )
                "move-child" -> MoveChild(
                    parent = requiredLong(obj, "parent"),
                    child = requiredLong(obj, "child"),
                    index = requiredInt(obj, "index"),
                )
                else -> throw LuiBackendException("unknown patch operation: $op")
            }
        }
    }
}

class LuiPatchBatch(val generation: Int, val ops: List<LuiPatchOp>) {
    companion object {
        private val json = Json { ignoreUnknownKeys = true }

        fun parse(source: String): LuiPatchBatch {
            val decoded = try {
                json.parseToJsonElement(source)
            } catch (error: Exception) {
                throw LuiBackendException(error.message ?: "invalid patch batch")
            }
            val obj = decoded as? JsonObject
                ?: throw LuiBackendException("patch batch must be an object")
            val generation = obj["generation"]?.jsonPrimitive?.intOrNull
                ?: throw LuiBackendException("missing 'generation'")
            val ops = (obj["ops"] as? kotlinx.serialization.json.JsonArray)
                ?.map(LuiPatchOp::of)
                ?: throw LuiBackendException("missing 'ops'")
            return LuiPatchBatch(generation, ops)
        }
    }
}
