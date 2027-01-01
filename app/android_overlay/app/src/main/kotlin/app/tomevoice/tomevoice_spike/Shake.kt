package app.tomevoice.tomevoice_spike

import android.app.Activity
import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Tells the app that the phone was shaken (problem_notes.dart), while the
 * reader has that turned on and Anagnost is in front: behind another app, or
 * with the screen off, the sensor is let go.
 *
 * What a shake is goes by the rule of Square's seismic (Apache-2.0): over
 * the last half second, three readings in four of more than 13 m/s². A phone
 * put down hard, or carried at a run, has its quiet moments between.
 */
class Shake(activity: Activity, engine: FlutterEngine) : SensorEventListener {
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)

    /** The last readings: when (ns), and whether each was a hard one. */
    private val readings = ArrayDeque<Pair<Long, Boolean>>()
    private var inFront = false
    private var listening = false

    /** When the last shake was told: one goes on for a second or two. */
    private var toldAt = 0L

    init {
        current = this
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listen" -> {
                    wanted = call.arguments == true
                    follow()
                    result.success(listening)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun front(now: Boolean) {
        inFront = now
        follow()
    }

    private fun follow() {
        val should = wanted && inFront
        if (should == listening) return
        if (should) {
            // The plain accelerometer, which the phone keeps running for
            // turning the screen, about 16 readings a second.
            val manager = sensors ?: return
            val sensor = manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) ?: return
            listening = manager.registerListener(this, sensor, SensorManager.SENSOR_DELAY_UI)
        } else {
            sensors?.unregisterListener(this)
            listening = false
            readings.clear()
        }
    }

    override fun onSensorChanged(event: SensorEvent) {
        val (x, y, z) = event.values
        readings.addLast(event.timestamp to (x * x + y * y + z * z > HARD * HARD))
        while (event.timestamp - readings.first().first > WINDOW) readings.removeFirst()
        // At least a quarter of a second of them, and four.
        if (readings.size < 4 || event.timestamp - readings.first().first < WINDOW / 2) return
        if (readings.count { it.second } * 4 < readings.size * 3) return
        readings.clear()
        if (event.timestamp - toldAt < AGAIN) return
        toldAt = event.timestamp
        channel.invokeMethod("shaken", null)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    /** Let go with its activity; the channel only if no newer one has it. */
    fun close() {
        front(false)
        if (current !== this) return
        channel.setMethodCallHandler(null)
        current = null
    }

    companion object {
        const val CHANNEL = "anagnost/shake"
        private const val HARD = 13f
        private const val WINDOW = 500_000_000L
        private const val AGAIN = 2_000_000_000L
        private var current: Shake? = null

        /** The reader's choice, which outlives an activity as the app itself does. */
        private var wanted = false
    }
}
