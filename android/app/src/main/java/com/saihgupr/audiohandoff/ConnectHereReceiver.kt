package com.saihgupr.audiohandoff

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * ADB / automation entry point for the TV dashboard's "Connect Headphones Here" action.
 *
 *   adb shell am broadcast -a com.saihgupr.audiohandoff.CONNECT_HERE \
 *       -n com.saihgupr.audiohandoff/.ConnectHereReceiver
 */
class ConnectHereReceiver : BroadcastReceiver() {

    companion object {
        const val ACTION_CONNECT_HERE = "com.saihgupr.audiohandoff.CONNECT_HERE"
        private const val TAG = "AHConnectHere"
    }

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != ACTION_CONNECT_HERE) return
        Log.i(TAG, "Connect-here broadcast received")
        AudioHandoffService.startService(context)
        HandoffCoordinator.getInstance(context).requestManualTakeover()
    }
}
