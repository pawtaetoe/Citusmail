// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.PowerManager
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * Makes the vectors of mail stored without one (mail from before 0.6.8, or
 * stored by the background check), newest first, only while the phone is
 * charging, its battery is not low and it is idle: WorkManager's own
 * constraints, which need no permission. Dart asks [power] before each
 * batch and stops in battery saving or once unplugged; when WorkManager
 * stops the work (a constraint no longer holds), Dart is told to stop
 * after the step under way ([DartWorker]). Resumable: the next run goes
 * on with the rest.
 */
class VectorBackfillWorker(context: Context, params: WorkerParameters) :
    DartWorker(context, params, ENTRY_POINT, "vector backfill") {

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
         * Whether the phone is plugged in, in battery saving, low on
         * battery, and on a network that isn't metered (Wi-Fi rather than
         * mobile data): from the sticky battery broadcast, PowerManager
         * and ConnectivityManager (ACCESS_NETWORK_STATE, already declared
         * for WorkManager's network constraint; no other permission).
         */
        fun power(context: Context): Map<String, Boolean> {
            val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
            val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
            val low = level >= 0 && scale > 0 && level * 100 / scale <= 15
            val saving = context.getSystemService(PowerManager::class.java)?.isPowerSaveMode ?: false
            val connectivity = context.getSystemService(ConnectivityManager::class.java)
            val unmetered = try {
                connectivity != null &&
                    connectivity.activeNetwork != null &&
                    !connectivity.isActiveNetworkMetered
            } catch (e: SecurityException) {
                false
            }
            return mapOf(
                "charging" to plugged,
                "powerSave" to saving,
                "batteryLow" to low,
                "unmetered" to unmetered,
            )
        }
    }
}
