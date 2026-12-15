package team.gdb.caelo

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Process
import java.net.ConnectException
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLException

/** Bind DNS and HTTPS to the same VPN Network. A disappearing tunnel must
 * never turn a direct response from Wi-Fi or mobile into a successful test.
 * Only categorical results and HTTP status codes cross the channel. */
internal object VpnTrafficCheck {
    private fun reply(stage: String, error: String? = null, code: Int? = null) =
        mapOf("stage" to stage, "error" to error, "http" to code)

    fun run(manager: ConnectivityManager, target: String): Map<String, Any?> {
        val service = CaeloVpnService.current() ?: return reply("vpn", "unavailable")
        val session = service.session
        var stage = "vpn"
        var connection: HttpsURLConnection? = null
        return try {
            val network = manager.activeNetwork ?: return reply(stage, "unavailable")
            val caps = manager.getNetworkCapabilities(network)
            if (!CaeloVpnService.running || caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != true ||
                (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && caps.ownerUid >= 0 && caps.ownerUid != Process.myUid())
            ) return reply(stage, "unavailable")

            val url = URL(target)
            if (url.protocol != "https") return reply(stage, "invalid")
            stage = "dns"
            if (network.getAllByName(url.host).isEmpty()) return reply(stage, "dns")
            stage = "tcp"
            val request = network.openConnection(url, Proxy.NO_PROXY) as HttpsURLConnection
            connection = request
            request.connectTimeout = 4000
            request.readTimeout = 4000
            request.useCaches = false
            request.instanceFollowRedirects = false
            request.setRequestProperty("Connection", "close")
            request.connect()
            stage = "http"
            val code = request.responseCode
            if (code !in 200..299) return reply(stage, "http_status", code)
            stage = "body"
            val valid = if (url.path.endsWith("/generate_204")) code == 204 else {
                request.inputStream.use { stream ->
                    var count = 0
                    val buffer = ByteArray(1024)
                    while (count <= 4096) {
                        val n = stream.read(buffer)
                        if (n < 0) break
                        count += n
                    }
                    count in 1..4096
                }
            }
            if (!CaeloVpnService.running || CaeloVpnService.current() !== service ||
                session != service.session || network != manager.activeNetwork
            ) return reply("vpn", "changed")
            if (valid) reply("complete", code = code) else reply(stage, "invalid_body", code)
        } catch (_: UnknownHostException) {
            reply("dns", "dns")
        } catch (_: SSLException) {
            reply("tls", "tls")
        } catch (_: ConnectException) {
            reply("tcp", "connect")
        } catch (_: SocketTimeoutException) {
            reply(stage, "timeout")
        } catch (_: Exception) {
            reply(stage, "failed")
        } finally {
            connection?.disconnect()
        }
    }
}
