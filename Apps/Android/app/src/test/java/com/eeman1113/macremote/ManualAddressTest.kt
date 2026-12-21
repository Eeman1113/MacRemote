package com.eeman1113.macremote

import com.eeman1113.macremote.client.ManualAddress
import com.eeman1113.macremote.client.ManualAddress.Result
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ManualAddressTest {
    private fun ok(address: String, port: String = "52555") = ManualAddress.parse(address, port)

    @Test
    fun parsesHostsAndPorts() {
        assertEquals(Result.Ok("100.101.102.103", 52555), ok("  100.101.102.103  "))
        assertEquals(Result.Ok("my-mac.tailnet.ts.net", 52555), ok("my-mac.tailnet.ts.net"))
        assertEquals(Result.Ok("my-mac.tailnet.ts.net", 52555), ok("my-mac.tailnet.ts.net."))
        assertEquals(Result.Ok("100.1.2.3", 6000), ok("100.1.2.3:6000"))
        assertEquals(Result.Ok("host", 7000), ok("https://host:7000/path"))
        assertEquals(Result.Ok("host", 52555), ok("HTTP://host/"))
        assertEquals(Result.Ok("fd7a:115c:a1e0::1", 52555), ok("fd7a:115c:a1e0::1"))
        assertEquals(Result.Ok("fd7a:115c:a1e0::1", 9000), ok("[fd7a:115c:a1e0::1]:9000"))
        assertEquals(Result.Ok("fd7a:115c:a1e0::1", 52555), ok("[fd7a:115c:a1e0::1]"))
        assertEquals(Result.Ok("host", 1234), ok("host", " 1234 "))
    }

    @Test
    fun rejectsBadInput() {
        assertTrue(ok("   ") is Result.Error)
        assertTrue(ok("host", "") is Result.Error)
        assertTrue(ok("host", "0") is Result.Error)
        assertTrue(ok("host", "65536") is Result.Error)
        assertTrue(ok("host:abc") is Result.Error)
        assertTrue(ok("my mac") is Result.Error)
    }
}
