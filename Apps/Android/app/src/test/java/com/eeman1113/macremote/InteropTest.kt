package com.eeman1113.macremote

import com.eeman1113.macremote.protocol.ButtonAction
import com.eeman1113.macremote.protocol.ClientHandshake
import com.eeman1113.macremote.protocol.CommandEnvelope
import com.eeman1113.macremote.protocol.HandshakeMessage
import com.eeman1113.macremote.protocol.KeyModifier
import com.eeman1113.macremote.protocol.MacKeyCode
import com.eeman1113.macremote.protocol.MouseButton
import com.eeman1113.macremote.protocol.PairedPeer
import com.eeman1113.macremote.protocol.PairingCrypto
import com.eeman1113.macremote.protocol.RemoteCommand
import com.eeman1113.macremote.protocol.SecureConnection
import com.eeman1113.macremote.protocol.SessionCipher
import com.eeman1113.macremote.protocol.WireCoding
import com.eeman1113.macremote.protocol.WireMessage
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.net.InetSocketAddress
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

class ProtocolUnitTest {
    @Test
    fun sessionCipherRoundTripAndReplayFails() {
        val a = ByteArray(32) { 1 }
        val b = ByteArray(32) { 2 }
        val phone = SessionCipher(a, b)
        val mac = SessionCipher(b, a)
        val sealed = phone.seal("hello".toByteArray())
        assertEquals(5 + 16, sealed.size)
        assertArrayEquals("hello".toByteArray(), mac.open(sealed))
        try {
            mac.open(sealed)
            throw AssertionError("replay accepted")
        } catch (e: SessionCipher.AuthenticationFailed) { }
    }

    @Test
    fun commandEncoding() {
        val json = WireCoding.encodeCommand(RemoteCommand.Key(MacKeyCode.code('c')!!, setOf(KeyModifier.SHIFT, KeyModifier.COMMAND)))
        assertEquals("keyboard.key", json.getString("type"))
        assertEquals("[\"command\",\"shift\"]", json.getJSONArray("modifiers").toString())
        val env = CommandEnvelope(command = RemoteCommand.MovePointer(1.0, -2.5))
        assertEquals(false, env.wantsResponse)
    }

    @Test
    fun shortCodeIsSixDigits() {
        val code = PairingCrypto.shortCode(ByteArray(32), ByteArray(32) { 9 }, ByteArray(32) { 3 }, ByteArray(32) { 4 })
        assertEquals(6, code.length)
    }
}

/**
 * End-to-end against the Swift reference host (MacRemoteKit's ServerHandshake). Run with
 * `MACREMOTE_TEST_PORT=52555 ./gradlew testDebugUnitTest` while the TestHost binary is listening.
 */
class InteropTest {
    private val port = System.getenv("MACREMOTE_TEST_PORT")?.toIntOrNull()
    private val deviceId = UUID.fromString(System.getenv("MACREMOTE_TEST_DEVICE") ?: UUID.randomUUID().toString())

    private sealed class Event {
        data class Handshake(val message: HandshakeMessage) : Event()
        data class Message(val message: WireMessage) : Event()
        data class Closed(val reason: SecureConnection.CloseReason) : Event()
        data object Ready : Event()
    }

    private class Session(port: Int) {
        val executor = Executors.newSingleThreadExecutor()
        val events = LinkedBlockingQueue<Event>()
        val connection = SecureConnection(InetSocketAddress("127.0.0.1", port), executor)

        init {
            connection.onReady = { events.add(Event.Ready) }
            connection.onHandshake = { events.add(Event.Handshake(it)) }
            connection.onMessage = { events.add(Event.Message(it)) }
            connection.onClose = { events.add(Event.Closed(it)) }
            connection.start()
        }

        fun next(): Event = events.poll(10, TimeUnit.SECONDS) ?: throw AssertionError("Timed out waiting for an event")

        /** Runs the handshake inside the connection's callbacks, as the app does, so the upgrade can't race. */
        fun drive(handshake: ClientHandshake, onPaired: (PairedPeer) -> Unit = {}): Pair<PairedPeer, SessionCipher> {
            val done = LinkedBlockingQueue<Result<Pair<PairedPeer, SessionCipher>>>()
            executor.submit {
                connection.onReady = { connection.sendHandshake(handshake.start()) }
                connection.onHandshake = { message ->
                    for (action in handshake.receive(message)) {
                        when (action) {
                            is ClientHandshake.Action.Send -> connection.sendHandshake(action.message)
                            is ClientHandshake.Action.ShowCode -> {
                                println("ANDROID_CODE ${action.code}")
                                for (a in handshake.confirmCode()) if (a is ClientHandshake.Action.Send) connection.sendHandshake(a.message)
                            }
                            is ClientHandshake.Action.Paired -> onPaired(action.peer)
                            is ClientHandshake.Action.Established -> {
                                connection.upgrade(action.cipher)
                                done.add(Result.success(action.host to action.cipher))
                            }
                            is ClientHandshake.Action.Failed -> done.add(Result.failure(AssertionError("Handshake failed: ${action.message}")))
                        }
                    }
                }
            }.get()
            // onReady may already have fired before we swapped the handler in.
            if (events.peek() == Event.Ready) {
                events.poll()
                executor.submit { connection.sendHandshake(handshake.start()) }.get()
            }
            val result = done.poll(10, TimeUnit.SECONDS) ?: throw AssertionError("Handshake timed out: ${events.toList()}")
            return result.getOrThrow()
        }

        fun send(message: WireMessage) = executor.submit { connection.send(message) }.get()
    }

    @Test
    fun pairThenReconnectAndExchangeTraffic() {
        assumeTrue("Set MACREMOTE_TEST_PORT to run against the Swift test host", port != null)
        var paired: PairedPeer? = null

        // 1. Pair.
        Session(port!!).run {
            val (host, _) = drive(ClientHandshake(deviceId, "Pixel Test ✓", ClientHandshake.Mode.Pair)) { paired = it }
            assertNotNull(paired)
            assertEquals(host.id, paired!!.id)

            val state = (next() as Event.Message).message as WireMessage.State
            assertEquals("TestHost", state.state.hostName)
            assertEquals("Test Song", state.state.nowPlaying?.title)
            val apps = (next() as Event.Message).message as WireMessage.Apps
            assertEquals(2, apps.apps.size)
            val art = (next() as Event.Message).message as WireMessage.ArtworkMessage
            assertEquals("art1", art.artwork.id)

            send(WireMessage.Ping(7))
            assertEquals(WireMessage.Pong(7), (next() as Event.Message).message)
            executor.submit { connection.close() }.get()
        }

        // 2. Reconnect as a trusted phone and send every kind of command.
        Session(port).run {
            drive(ClientHandshake(deviceId, "Pixel Test ✓", ClientHandshake.Mode.Authenticate(paired!!)))
            repeat(3) { next() } // state, apps, artwork

            val commands = listOf(
                RemoteCommand.PlayPause, RemoteCommand.NextTrack, RemoteCommand.PreviousTrack, RemoteCommand.Seek(42.5),
                RemoteCommand.SetVolume(0.25), RemoteCommand.StepVolume(-0.0625), RemoteCommand.SetMuted(true), RemoteCommand.ToggleMute,
                RemoteCommand.Button(MouseButton.RIGHT, ButtonAction.CLICK), RemoteCommand.Button(MouseButton.LEFT, ButtonAction.DOWN),
                RemoteCommand.Key(MacKeyCode.code('c')!!, setOf(KeyModifier.COMMAND, KeyModifier.SHIFT)),
                RemoteCommand.Key(MacKeyCode.RETURN),
                RemoteCommand.TypeText("héllo wörld 👋 \"quoted\" / slash"),
                RemoteCommand.LaunchApp("com.apple.Safari"), RemoteCommand.ActivateApp("com.apple.Music"),
                RemoteCommand.Sleep, RemoteCommand.DisplaySleep, RemoteCommand.Brightness(true),
                RemoteCommand.LockScreen,
            )
            val ids = mutableMapOf<UUID, RemoteCommand>()
            send(WireMessage.Command(CommandEnvelope(command = RemoteCommand.MovePointer(12.0, -3.5))))
            send(WireMessage.Command(CommandEnvelope(command = RemoteCommand.Scroll(0.0, 4.25))))
            for (command in commands) {
                val envelope = CommandEnvelope(command = command)
                ids[envelope.id] = command
                send(WireMessage.Command(envelope))
            }
            var errors = 0
            repeat(commands.size) {
                val response = (next() as Event.Message).message as WireMessage.Response
                val command = ids.remove(response.id) ?: throw AssertionError("Unknown response id")
                if (command == RemoteCommand.LockScreen) {
                    assertEquals("permissionDenied", response.error?.code)
                    errors++
                } else {
                    assertEquals("Unexpected error for $command: ${response.error}", null, response.error)
                }
            }
            assertEquals(1, errors)
            assertTrue(ids.isEmpty())

            send(WireMessage.Goodbye("bye"))
            val closed = next()
            assertTrue("Expected close, got $closed", closed is Event.Closed)
        }
    }
}
