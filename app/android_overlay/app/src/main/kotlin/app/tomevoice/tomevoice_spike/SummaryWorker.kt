package app.tomevoice.tomevoice_spike

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager
import androidx.work.WorkRequest
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Goes on with the articles' summaries once the phone is on its charger,
 * which they wait for (article_metadata.dart), whether or not Anagnost is
 * still running by then: Android often closes it between an article saved
 * and the charger at night.
 *
 * The work is the app's own engine's (ReadingCore), started with no screen
 * if it is not up, so that the library never has two that write it; opened
 * meanwhile, the app shows on that same engine. Asked with "summaries", and
 * by [asked] from an engine that was not listening yet, Dart answers with
 * [answer]. WorkManager gives a run ten minutes: near their end, or
 * unplugged, Dart is told to hold ("summariesHold"), which keeps what is
 * read of an article, and with some left there is another run.
 */
class SummaryWorker(context: Context, params: WorkerParameters) : Worker(context, params) {

    private val done = CountDownLatch(1)

    /** Whether some still wait: so with no answer. */
    @Volatile
    private var left = true

    override fun doWork(): Result {
        // An engine of theirs has the library: in a moment.
        if (NovelCheckWorker.running.get() || MemoryBuildWorker.running.get()) return Result.retry()
        val app = applicationContext
        val main = Handler(Looper.getMainLooper())
        current = this
        try {
            main.post {
                try {
                    ReadingCore.runInBackground(app)
                    ReadingCore.event(mapOf("type" to "summaries"))
                } catch (t: Throwable) {
                    done.countDown()
                }
            }
            val end = SystemClock.elapsedRealtime() + TimeUnit.MINUTES.toMillis(RUN_MINUTES)
            while (!done.await(1, TimeUnit.SECONDS)) {
                if (!isStopped && SystemClock.elapsedRealtime() < end) continue
                ReadingCore.event(mapOf("type" to "summariesHold"))
                done.await(HOLD_SECONDS, TimeUnit.SECONDS)
                break
            }
        } finally {
            current = null
            // With no screen and nothing read aloud, the engine goes.
            main.post { ReadingCore.idle() }
        }
        return if (left) Result.retry() else Result.success()
    }

    companion object {
        private const val WORK = "summaries"
        private const val RUN_MINUTES = 8L
        private const val HOLD_SECONDS = 20L

        /** The run going on, if any. */
        @Volatile
        private var current: SummaryWorker? = null

        /** Whether a run waits for Dart, which has just started. */
        fun asked(): Boolean = current != null

        /** Dart's answer: it has stopped, with some still [left] or none. */
        fun answer(left: Boolean) {
            val run = current ?: return
            run.left = left
            run.done.countDown()
        }

        /** Some summaries wait, or none any more: a run when the phone next charges, or none. */
        fun schedule(context: Context, waiting: Boolean) {
            val wm = WorkManager.getInstance(context)
            if (!waiting) {
                // Not the run that is just finishing them.
                if (current == null) wm.cancelUniqueWork(WORK)
                return
            }
            val request = OneTimeWorkRequest.Builder(SummaryWorker::class.java)
                .setConstraints(Constraints.Builder().setRequiresCharging(true).build())
                .setBackoffCriteria(BackoffPolicy.LINEAR, WorkRequest.MIN_BACKOFF_MILLIS, TimeUnit.MILLISECONDS)
                .build()
            wm.enqueueUniqueWork(WORK, ExistingWorkPolicy.KEEP, request)
        }
    }
}
