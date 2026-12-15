package team.gdb.caelo

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

/** Caelo excludes itself from VPN routing. Follow the app's default path. */
class AccessNetworkStream(context: Context) : EventChannel.StreamHandler {
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var callback: ConnectivityManager.NetworkCallback? = null

    private fun kind(caps: NetworkCapabilities?): String {
        if (caps == null) return "unknown"
        val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val mobile = caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)
        return when {
            wifi == mobile -> "unknown"
            wifi -> "wifi"
            else -> "mobile"
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        val next = object : ConnectivityManager.NetworkCallback() {
            private var active: Network? = null

            override fun onAvailable(network: Network) {
                main.post { if (callback === this) active = network }
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                main.post {
                    if (callback === this && active == network) events.success(kind(caps))
                }
            }

            override fun onLost(network: Network) {
                main.post {
                    if (callback === this && active == network) {
                        active = null
                        events.success("offline")
                    }
                }
            }
        }
        try {
            callback = next
            manager.registerDefaultNetworkCallback(next)
            val initial = manager.activeNetwork
            events.success(if (initial == null) "offline" else kind(manager.getNetworkCapabilities(initial)))
        } catch (_: RuntimeException) {
            onCancel(null)
            events.success("unknown")
        }
    }

    override fun onCancel(arguments: Any?) {
        val old = callback ?: return
        callback = null
        runCatching { manager.unregisterNetworkCallback(old) }
    }
}
