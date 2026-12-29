package io.fortisnet.vpn

import java.net.URL
import javax.net.ssl.HttpsURLConnection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AppReleaseTest {
    @Test fun releaseHeadersArePresentBeforeConnecting() {
        // No socket is opened until connect or a response read.
        val request = URL("https://vpn.fortisnet.io/api/lease").openConnection() as HttpsURLConnection
        request.withAppRelease()
        assertTrue(BuildConfig.VERSION_NAME.isNotBlank())
        assertTrue(BuildConfig.VERSION_CODE > 0)
        assertEquals("${BuildConfig.VERSION_NAME}+${BuildConfig.VERSION_CODE}", request.getRequestProperty("X-Fortis-App"))
        assertEquals("android", request.getRequestProperty("X-Fortis-Platform"))
    }
}
