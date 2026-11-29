// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.concurrent.futures.CallbackToFutureAdapter
import androidx.work.ListenableWorker
import androidx.work.WorkerParameters
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.embedding.engine.FlutterEngine
import java.util.concurrent.TimeUnit

/**
 * WorkManager work done by one of the app's Dart entry points in a
 * background engine ([BackgroundDart]), under constraints its subclass
 * schedules it with: the vector backfill, "Available offline". Dart calls
 * "done" when it is; when WorkManager stops the work (a constraint no
 * longer holds), Dart is told to "stop" after the step under way, and the
 * engine goes a little later in any case. What is done is stored, so the
 * next run goes on with the rest.
 */
abstract class DartWorker(
    context: Context,
    params: WorkerParameters,
    private val entryPoint: String,
    private val label: String,
) : ListenableWorker(context, params) {

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null

    override fun startWork(): ListenableFuture<Result> =
        CallbackToFutureAdapter.getFuture { completer ->
            var finished = false
            fun finish(result: Result) {
                if (finished) return
                finished = true
                Log.i("Citusmail", "$label finished: $result")
                main.post { engine?.let(BackgroundDart::destroy); engine = null }
                completer.set(result)
            }
            main.post {
                engine = BackgroundDart.start(applicationContext, entryPoint) {
                    finish(Result.success())
                }
            }
            // WorkManager allows 10 minutes; what is done is stored.
            main.postDelayed({ finish(Result.success()) }, TimeUnit.MINUTES.toMillis(9))
            "citusmail $label"
        }

    override fun onStopped() {
        // A constraint no longer holds: Dart stops after its step, and the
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
}
