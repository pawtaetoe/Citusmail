// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

package com.fluminaris.citusmail

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

/**
 * "citusmail/power-changes": tells the app's engine when the phone is
 * plugged in or out, its battery gets low or okay, battery saving turns
 * on or off, or the network becomes metered or not ("Available offline"
 * starts again when it may). Only while Dart listens: a receiver for
 * those rare broadcasts (no sticky ACTION_BATTERY_CHANGED, which comes
 * often) and the default network's callback, which says only when
 * "metered" changes. No permission beyond ACCESS_NETWORK_STATE, already
 * declared.
 */
class PowerChanges(private val context: Context) : EventChannel.StreamHandler {
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var receiver: BroadcastReceiver? = null
    private var network: ConnectivityManager.NetworkCallback? = null
    private var unmetered: Boolean? = null

    companion object {
        fun register(messenger: BinaryMessenger, context: Context) {
            EventChannel(messenger, "citusmail/power-changes")
                .setStreamHandler(PowerChanges(context.applicationContext))
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
            addAction(Intent.ACTION_BATTERY_LOW)
            addAction(Intent.ACTION_BATTERY_OKAY)
            addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
        }
        val power = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = tell()
        }
        // System broadcasts alone: none from other apps.
        ContextCompat.registerReceiver(context, power, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
        receiver = power
        val connectivity = context.getSystemService(ConnectivityManager::class.java) ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                metered(capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))
            }

            override fun onLost(network: Network) = metered(false)
        }
        try {
            // How it is now, so that the first network after none (Wi-Fi
            // found while offline, when no callback comes at registering)
            // counts as a change.
            unmetered = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
                ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) ?: false
            // minSdk is 24 (N): the callback's own thread before Android 8.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                connectivity.registerDefaultNetworkCallback(callback, main)
            } else {
                connectivity.registerDefaultNetworkCallback(callback)
            }
            network = callback
        } catch (e: SecurityException) {
            // Without the network's state, only the power changes are told.
        } catch (e: RuntimeException) {
            // Too many callbacks registered in this process: likewise.
        }
    }

    override fun onCancel(arguments: Any?) {
        receiver?.let { context.unregisterReceiver(it) }
        receiver = null
        network?.let {
            context.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(it)
        }
        network = null
        unmetered = null
        sink = null
    }

    /** On the main thread (before Android 8, on the callback's thread). */
    private fun metered(notMetered: Boolean) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            main.post { metered(notMetered) }
            return
        }
        // Null once cancelled: a call still posted from before is dropped.
        val before = unmetered ?: return
        unmetered = notMetered
        if (before != notMetered) tell()
    }

    private fun tell() {
        sink?.success(true)
    }
}
