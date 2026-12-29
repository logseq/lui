package dev.lui

import android.graphics.RectF
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import app.cash.paparazzi.DeviceConfig
import app.cash.paparazzi.Paparazzi
import java.io.File
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class LuiContainerParityTest {
    @get:Rule val paparazzi = Paparazzi(deviceConfig = DeviceConfig.PIXEL_5.copy(softButtons = false, screenWidth = 1600, density = com.android.resources.Density.MEDIUM))

    @Test fun reportsHostAppearance() {
        val events = mutableListOf<LuiEvent.EnvironmentChanged>()
        val backend = LuiBackend(onEvent = { if (it is LuiEvent.EnvironmentChanged) events.add(it) })
        check(backend.applyBatch("""{"generation":1,"ops":[
          {"op":"create-node","id":1,"kind":"column"},
          {"op":"set-prop","id":1,"property":"width","value":180},
          {"op":"set-prop","id":1,"property":"environment-enabled","value":true}
        ]}"""))
        paparazzi.snapshot(name = "host-appearance") {
            LuiTheme(dark = true) { backend.Content(1) }
        }
        check(events.any { it.node == 1L && it.dark && it.width > 180.0 }) { events }
    }

    @Test fun mountedFrames() {
        val path = File("../../../test/fixtures/layout/containers.json")
        val cases = Json.parseToJsonElement(path.readText()).jsonArray
        for ((index, entry) in cases.withIndex()) {
            val fixture = entry.jsonObject
            val name = fixture.getValue("name").jsonPrimitive.content
            val backend = LuiBackend(onEvent = {})
            val inspection = backend.inspect()
            var frames: Map<Long, RectF> = emptyMap()
            var scale = 1f
            val ops = buildJsonArray {
                fun node(id: Int, kind: String, props: JsonObject) {
                    addJsonObject {
                        put("op", "create-node")
                        put("id", id)
                        put("kind", kind)
                    }
                    for ((key, value) in props) {
                        addJsonObject {
                            put("op", "set-prop")
                            put("id", id)
                            put("property", key)
                            put("value", value)
                        }
                    }
                    if (id > 1) addJsonObject {
                        put("op", "insert-child")
                        put("parent", 1)
                        put("child", id)
                        put("index", id - 2)
                    }
                }
                node(1, fixture.getValue("kind").jsonPrimitive.content, fixture.getValue("props").jsonObject)
                fixture.getValue("items").jsonArray.forEachIndexed { i, props -> node(i + 2, "box", props.jsonObject) }
            }
            check(backend.applyBatch("""{"generation":1,"ops":$ops}""")) { "$name: ${backend.lastError}" }
            paparazzi.snapshot(name = "container-$index") {
                LuiTheme {
                    Box(Modifier.drawWithContent {
                        drawContent()
                        frames = inspection.screenFrames()
                        scale = density
                    }) { backend.Content(1) }
                }
            }
            inspection.close()
            val parent = checkNotNull(frames[1L]) { "$name: no parent frame" }
            fixture.getValue("frames").jsonArray.forEachIndexed { i, expected ->
                val frame = checkNotNull(frames[i + 2L]) { "$name: no frame for item $i" }
                val actual = listOf(frame.left - parent.left, frame.top - parent.top, frame.width(), frame.height())
                    .map { (it / scale).toDouble() }
                expected.jsonArray.forEachIndexed { axis, value ->
                    assertEquals("$name: item $i, coordinate $axis", value.jsonPrimitive.double, actual[axis], 1.0)
                }
            }
        }
    }
}
