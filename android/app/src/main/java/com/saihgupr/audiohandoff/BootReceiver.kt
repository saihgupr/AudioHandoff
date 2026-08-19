package com.saihgupr.audiohandoff

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == Intent.ACTION_BOOT_COMPLETED) {
            Log.i("AHBootReceiver", "Boot completed received. Starting AudioHandoffService...")
            AudioHandoffService.startService(context)
        }
    }
}
