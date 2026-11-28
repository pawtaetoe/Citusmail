// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.TimeUnit

/**
 * Makes the vectors of mail stored without one (mail from before 0.6.8, or
 * stored by the background check), newest first, only while the phone is
 * charging, its battery is not low and it is idle: WorkManager's own
 * constraints, which need no permission. Dart asks [power] before each
 * batch and stops in battery saving or once unplugged; when WorkManager
 * stops the work (a constraint no longer holds), Dart is told to stop
 * after the step under way. Resumable: the next run goes on with the rest.
 */
class VectorBackfillWorker(context: Context, params: WorkerParameters) :
    ListenableWorker(context, params) {

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null

    override fun startWork(): ListenableFuture<Result> =
        CallbackToFutureAdapter.getFuture { completer ->
            var finished = false
            fun finish(result: Result) {
                if (finished) return
                finished = true
                Log.i("Citusmail", "vector backfill finished: $result")
                main.post { engine?.let(BackgroundDart::destroy); engine = null }
                completer.set(result)
            }
            main.post {
                engine = BackgroundDart.start(applicationContext, ENTRY_POINT) {
                    finish(Result.success())
                }
            }
            // WorkManager allows 10 minutes; what is done is stored.
            main.postDelayed({ finish(Result.success()) }, TimeUnit.MINUTES.toMillis(9))
            "citusmail vector backfill"
        }

    override fun onStopped() {
        // Unplugged, or no longer idle: Dart stops after its step, and the
        // engine goes a little later in any case.
        main.post {
            val running = engine ?: return@post
            BackgroundDart.tell(running, "stop")
            main.postDelayed({
                if (engine == running) {
                    BackgroundDart.destroy(running)
                    engine = null
                }
            }, TimeUnit.SECONDS.toMillis(5))
        }
    }

    companion object {
        const val ENTRY_POINT = "vectorBackfillMain"
        private const val NAME = "citusmail-vector-backfill"

        /** Twice a day at most, and only when every constraint holds. */
        fun schedule(context: Context) {
            val constraints = Constraints.Builder()
                .setRequiresCharging(true)
                .setRequiresBatteryNotLow(true)
                .setRequiresDeviceIdle(true)
                .build()
            val request = PeriodicWorkRequestBuilder<VectorBackfillWorker>(12, TimeUnit.HOURS)
                .setConstraints(constraints)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                request,
            )
        }

        /**
         * Whether the phone is plugged in, in battery saving, and low on
         * battery: from the sticky battery broadcast and PowerManager (no
         * permission needed).
         */
        fun power(context: Context): Map<String, Boolean> {
            val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
            val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
            val low = level >= 0 && scale > 0 && level * 100 / scale <= 15
            val saving = context.getSystemService(PowerManager::class.java)?.isPowerSaveMode ?: false
            return mapOf("charging" to plugged, "powerSave" to saving, "batteryLow" to low)
        }
    }
}
