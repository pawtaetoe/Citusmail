// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

/**
 * "Available offline" while the app is closed: downloads the text of
 * recent mail (never its attachments), newest first, only on a network
 * that isn't metered (Wi-Fi), while the phone charges and its battery is
 * not low: WorkManager's own constraints, which need no permission
 * (ACCESS_NETWORK_STATE, which the network constraint reads, is already
 * declared). Dart asks [VectorBackfillWorker.power] before each batch and
 * stops off Wi-Fi, unplugged, low or in battery saving; when WorkManager
 * stops the work, Dart is told to stop after the batch under way
 * ([DartWorker]). With the setting off, Dart ends at once. Resumable.
 */
class OfflineMailWorker(context: Context, params: WorkerParameters) :
    DartWorker(context, params, ENTRY_POINT, "offline mail") {

    companion object {
        const val ENTRY_POINT = "offlineMailMain"
        private const val NAME = "citusmail-offline-mail"

        /** Every few hours at most, and only when every constraint holds. */
        fun schedule(context: Context) {
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.UNMETERED)
                .setRequiresCharging(true)
                .setRequiresBatteryNotLow(true)
                .build()
            val request = PeriodicWorkRequestBuilder<OfflineMailWorker>(6, TimeUnit.HOURS)
                .setConstraints(constraints)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                request,
            )
        }
    }
}
