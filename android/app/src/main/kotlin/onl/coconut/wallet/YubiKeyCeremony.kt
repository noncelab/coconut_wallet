package onl.coconut.wallet

import com.yubico.yubikit.core.YubiKeyConnection
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.ApplicationNotAvailableException
import com.yubico.yubikit.core.application.BadResponseException
import com.yubico.yubikit.core.application.CommandState
import com.yubico.yubikit.core.fido.CtapException
import com.yubico.yubikit.core.fido.FidoConnection
import com.yubico.yubikit.core.fido.FidoProtocol
import com.yubico.yubikit.core.smartcard.Apdu
import com.yubico.yubikit.core.smartcard.ApduException
import com.yubico.yubikit.core.smartcard.AppId
import com.yubico.yubikit.core.smartcard.SW
import com.yubico.yubikit.core.smartcard.SmartCardConnection
import com.yubico.yubikit.core.smartcard.SmartCardProtocol
import com.yubico.yubikit.fido.Cbor
import java.io.IOException
import java.nio.BufferUnderflowException
import java.nio.ByteBuffer

/**
 * One register or authenticate exchange (plan/CHANNEL-CONTRACT.md v2), the same steps as the iOS YubikeyCeremony.
 * CTAP2 commands are encoded and read here on top of the SDK's transport framing, so [perform] can stop before every
 * command, accept a makeCredential response without attStmt and check the whole assertion descriptor. No Android APIs:
 * the debug fixtures run it with the shared vectors in test/fixtures/yubikey (also used by the iOS tests).
 */
class YubiKeyCeremony private constructor(
    val requestId: String,
    val timeoutMs: Long,
    private val clientDataHash: ByteArray,
    private val registration: Registration?,
    private val allow: List<Pair<ByteArray, ByteArray>>, // credential ID to its stored COSE key
) {
    private class Registration(
        val rpName: String,
        val userName: String,
        val userId: ByteArray,
        val confirmHash: ByteArray,
        val exclude: List<ByteArray>,
    )

    /** [publicKeyCose] only for a registration. [signCount] is unsigned 32-bit. */
    class Result(val credentialId: ByteArray, val signCount: Long, val publicKeyCose: ByteArray?)

    companion object {
        /** Channel arguments; any violation throws (INVALID_ARGUMENT). Bytes are standard padded base64. */
        fun parse(
            method: String,
            args: Map<*, *>,
            decode: (String) -> ByteArray,
            encode: (ByteArray) -> String,
        ): YubiKeyCeremony {
            fun text(key: String) = (args[key] as String).also { require(it.isNotEmpty()) }
            fun bytes(value: Any?, sizes: IntRange): ByteArray {
                val bytes = decode(value as String)
                require(bytes.size in sizes && encode(bytes) == value)
                return bytes
            }
            require((args["rpId"] ?: YubiKeyVerifier.RP_ID) == YubiKeyVerifier.RP_ID)
            val timeout = args["timeoutMs"] ?: 60_000
            require((timeout is Int || timeout is Long) && (timeout as Number).toLong() > 0)
            val hash = bytes(args["clientDataHash"], 32..32)
            return when (method) {
                "register" -> {
                    val exclude = (args["excludeCredentialIds"] as List<*>).map { bytes(it, 1..1023) }
                    val confirmHash = bytes(args["confirmClientDataHash"], 32..32)
                    require(exclude.distinctBy { it.toList() }.size == exclude.size && !confirmHash.contentEquals(hash))
                    val registration =
                        Registration(text("rpName"), text("userName"), bytes(args["userId"], 16..16), confirmHash, exclude)
                    YubiKeyCeremony(text("requestId"), (timeout as Number).toLong(), hash, registration, emptyList())
                }
                "authenticate" -> {
                    val allow = (args["allow"] as List<*>).map {
                        val entry = it as Map<*, *>
                        val size = YubiKeyVerifier.COSE_SIZE
                        val cose = bytes(entry["publicKeyCose"], size..size).also(YubiKeyVerifier::publicKey)
                        bytes(entry["credentialId"], 1..1023) to cose
                    }
                    require(allow.isNotEmpty() && allow.distinctBy { it.first.toList() }.size == allow.size)
                    YubiKeyCeremony(text("requestId"), (timeout as Number).toLong(), hash, null, allow)
                }
                else -> throw IllegalArgumentException(method)
            }
        }
    }

    /**
     * Runs over [device]. [check] throws once the request was answered (cancel, timeout, background); it runs before
     * every command, so nothing reaches the key afterwards.
     */
    fun perform(
        device: YubiKeyDevice,
        state: CommandState,
        onKeepAlive: (Byte) -> Unit = {},
        check: () -> Unit,
    ): Result {
        // A key that cannot do FIDO over this connection (OTP only, FIDO applet off, U2F only, no getInfo), for register
        // and authenticate alike. NO_MATCHING_CREDENTIAL means a FIDO lookup found no match.
        val noFido2 = YubiKeyError("UNSUPPORTED_KEY", "noFido2")
        check()
        val connection: YubiKeyConnection = when {
            device.supportsConnection(FidoConnection::class.java) -> device.openConnection(FidoConnection::class.java)
            device.supportsConnection(SmartCardConnection::class.java) ->
                device.openConnection(SmartCardConnection::class.java)
            else -> throw noFido2 // a USB key with only its OTP keyboard enabled
        }
        connection.use {
            return try {
                val ctap = Ctap(it, state, onKeepAlive, check, noFido2)
                if (registration != null) register(ctap, registration) else authenticate(ctap)
            } catch (e: CtapException) {
                throw YubiKeyVerifier.ctapError(e.ctapError.toInt() and 0xff)
            } catch (_: ApduException) {
                throw YubiKeyError("INTERNAL")
            } catch (e: Exception) {
                throw if (e is BadResponseException || e.isMalformedResponse()) YubiKeyError("INVALID_RESPONSE") else e
            }
        }
    }

    // ② support → exclude pre-flight → ③ makeCredential (ES256, no options, attStmt never read) →
    // ④ up=false on the same connection.
    private fun register(ctap: Ctap, r: Registration): Result {
        YubiKeyVerifier.unsupportedReason(ctap.versions, ctap.options)?.let { throw YubiKeyError("UNSUPPORTED_KEY", it) }
        val groups = ctap.limits.groups(r.exclude, ListLimits.makeSize(r.rpName, r.userName, r.userId.size))
        var exclude = groups.firstOrNull() ?: emptyList()
        if (groups.size > 1 || exclude.size > 1) {
            // Resolve a multi-ID exclude list before the single, state-changing makeCredential.
            exclude = silent { search(groups) { listOf(probe(ctap, it)) } } ?: emptyList()
        }
        val parameters = mutableMapOf<Int, Any>(
            1 to clientDataHash,
            2 to mapOf("id" to YubiKeyVerifier.RP_ID, "name" to r.rpName),
            3 to mapOf("id" to r.userId, "name" to r.userName, "displayName" to r.userName),
            4 to listOf(mapOf("alg" to -7, "type" to "public-key")),
        )
        if (exclude.isNotEmpty()) parameters[5] = descriptors(exclude)
        val made = try {
            ctap.send(MAKE_CREDENTIAL, parameters)
        } catch (e: CtapException) {
            if (e.ctapError == CtapException.ERR_CREDENTIAL_EXCLUDED) throw YubiKeyError("ALREADY_REGISTERED")
            throw e
        }
        require(made[1] is String) // fmt is required even though attStmt may be left out (CTAP 2.3 §6.1)
        val credential = YubiKeyVerifier.parseRegistration(made[2] as ByteArray, r.exclude)
        ctap.limits.groups(listOf(credential.id), ListLimits.assertionSize) // ④ must fit, or LIST_LIMIT
        val key = listOf(credential.id to credential.publicKeyCose)
        val confirmed = silent { prove(ctap, key, r.confirmHash, up = false) }
        return Result(credential.id, confirmed.signCount, credential.publicKeyCose)
    }

    // up=false (silent) assertions: an option error (0x2B/0x2C) means the key refuses them, and ④ needs one, so the
    // key can never register.
    private fun <R> silent(assertions: () -> R): R = try {
        assertions()
    } catch (e: CtapException) {
        if (e.ctapError == CtapException.ERR_UNSUPPORTED_OPTION || e.ctapError == CtapException.ERR_INVALID_OPTION) {
            throw YubiKeyError("UNSUPPORTED_KEY", "confirmFailed")
        }
        throw e
    }

    // One group: the up=true assertion straight away. More groups (or that group refused as too large): up=false
    // pre-flight per group, then the up=true assertion with the one ID it selected.
    private fun authenticate(ctap: Ctap): Result {
        var groups = ctap.limits.groups(allow.map { it.first }, ListLimits.assertionSize)
        if (groups.size == 1) {
            val group = groups[0]
            try {
                val keys = allow.filter { key -> group.any { it.contentEquals(key.first) } }
                return prove(ctap, keys, clientDataHash, up = true)
            } catch (e: CtapException) {
                if (e.ctapError != CtapException.ERR_REQUEST_TOO_LARGE) throw e
                if (group.size == 1) throw YubiKeyError("LIST_LIMIT")
                groups = split(group)
            }
        }
        return search(groups) { group ->
            val id = probe(ctap, group)
            prove(ctap, allow.filter { it.first.contentEquals(id) }, clientDataHash, up = true)
        } ?: throw YubiKeyError("NO_MATCHING_CREDENTIAL")
    }

    /**
     * Contract "목록 길이", as iOS search(): groups in input order. A group the key refuses as too large (0x39, which
     * can be stricter than getInfo) is split in half and its halves go next; a single refused ID is dropped.
     * LIST_LIMIT only when no ID could be sent at all.
     */
    private fun <R> search(groups: List<List<ByteArray>>, attempt: (List<ByteArray>) -> R): R? {
        val pending = ArrayDeque(groups)
        var accepted = false
        while (true) {
            val group = pending.removeFirstOrNull() ?: break
            try {
                return attempt(group)
            } catch (e: CtapException) {
                when (e.ctapError) {
                    CtapException.ERR_NO_CREDENTIALS -> accepted = true
                    CtapException.ERR_REQUEST_TOO_LARGE ->
                        if (group.size > 1) split(group).asReversed().forEach(pending::addFirst)
                    else -> throw e
                }
            }
        }
        if (!accepted) throw YubiKeyError("LIST_LIMIT")
        return null
    }

    private fun split(group: List<ByteArray>) =
        (group.size / 2).let { listOf(group.subList(0, it), group.subList(it, group.size)) }

    // The silent assertion only selects an ID; authentication still needs the verified up=true proof.
    private fun probe(ctap: Ctap, group: List<ByteArray>) = assertion(ctap, group, ByteArray(32), up = false).id

    /** One assertion over [keys], verified with the stored key of the ID that answered. */
    private fun prove(ctap: Ctap, keys: List<Pair<ByteArray, ByteArray>>, hash: ByteArray, up: Boolean): Result {
        val answer = assertion(ctap, keys.map { it.first }, hash, up)
        val cose = keys.first { it.first.contentEquals(answer.id) }.second
        return Result(answer.id, YubiKeyVerifier.verifyAssertion(answer.authData, answer.signature, hash, cose, up), null)
    }

    private class Answer(val id: ByteArray, val authData: ByteArray, val signature: ByteArray)

    private fun assertion(ctap: Ctap, ids: List<ByteArray>, hash: ByteArray, up: Boolean): Answer {
        val response = ctap.send(
            GET_ASSERTION,
            mapOf(1 to YubiKeyVerifier.RP_ID, 2 to hash, 3 to descriptors(ids), 5 to mapOf("up" to up)),
        )
        return Answer(YubiKeyVerifier.pickCredential(response[1], ids), response[2] as ByteArray, response[3] as ByteArray)
    }

    /** The key's CTAP2 interface over its transport: HID (USB) or the FIDO applet (NFC, USB CCID). */
    private class Ctap(
        connection: YubiKeyConnection,
        private val state: CommandState,
        private val onKeepAlive: (Byte) -> Unit,
        private val check: () -> Unit,
        noFido2: YubiKeyError,
    ) {
        private val hid = (connection as? FidoConnection)?.let { FidoProtocol(HidKeepaliveConnection(it, onKeepAlive)) }
        private val card = (connection as? SmartCardConnection)?.let { SmartCardProtocol(it) }
        val versions: List<String>
        val options: Map<String, Any?>
        val limits: ListLimits

        init {
            // A U2F-only USB key answers CBOR with a CTAPHID error, so look at the HID capability first.
            if (hid != null && !hid.supports(FidoProtocol.Capability.CBOR.toInt())) throw noFido2
            try {
                card?.select(AppId.FIDO)
            } catch (_: ApplicationNotAvailableException) {
                throw noFido2 // no FIDO applet, e.g. another NFC card
            } catch (e: IOException) {
                // The SDK turns only 6A81·6A82·6D00 into ApplicationNotAvailableException; any other status the card
                // answered arrives as IOException("Unexpected SW"). The card answered, so it is not TAG_LOST.
                val sw = (e.cause as? ApduException)?.sw ?: throw e
                throw if (sw in NO_FIDO2_SW) noFido2 else YubiKeyError("INVALID_RESPONSE")
            }
            // getInfo: no CTAP2 is noFido2; any other failure is INVALID_RESPONSE.
            // Field checks follow the contract table "getInfo 값 검사" (cases in test/fixtures/yubikey, as on iOS).
            try {
                val info = send(GET_INFO, null)
                versions = (info[1] as List<*>).map { it as String }
                require((info[3] as ByteArray).size == 16) // aaguid
                require(4 !in info || info[4] is Map<*, *>) // options may be left out, but not sent as null
                options = (info[4] as Map<*, *>?)?.entries?.associate { (name, value) -> name as String to value as Boolean }
                    ?: emptyMap()
                // Unsigned integers: left out, or a non-negative integer below 2^63 (larger ones decode as BigInteger).
                fun unsigned(value: Any?) = (value is Int || value is Long) && (value as Number).toLong() >= 0
                require(UNSIGNED_FIELDS.all { it !in info || unsigned(info[it]) })
                fun limit(key: Int, absent: Int) =
                    (info[key] as Number?)?.toLong()?.coerceAtMost(Int.MAX_VALUE.toLong())?.toInt() ?: absent
                limits = ListLimits(count = limit(7, 1), idLength = limit(8, 1023), messageSize = limit(5, 1024))
            } catch (e: CtapException) {
                throw if (e.ctapError == CtapException.ERR_INVALID_COMMAND) noFido2 else YubiKeyError("INVALID_RESPONSE")
            } catch (e: ApduException) {
                throw if (e.sw in NO_FIDO2_SW) noFido2 else YubiKeyError("INVALID_RESPONSE")
            } catch (e: Exception) {
                throw if (e is BadResponseException || e.isMalformedResponse()) YubiKeyError("INVALID_RESPONSE") else e
            }
            if (versions.none { it.startsWith("FIDO_2_") }) throw noFido2
        }

        /** One CTAP2 command: [check] first, then the response map (status 0) or a CtapException. */
        fun send(command: Int, parameters: Map<Int, Any>?): Map<Int, *> {
            check()
            val request = byteArrayOf(command.toByte()) + (parameters?.let { Cbor.encode(it) } ?: ByteArray(0))
            val response = hid?.sendAndReceive(CTAPHID_CBOR, request, state) ?: nfcctap(request)
            if (response.isEmpty()) throw BadResponseException("Missing CTAP status")
            if (response[0] != 0.toByte()) throw CtapException(response[0])
            if (response.size == 1) return emptyMap<Int, Any>()
            val decoded = Cbor.decode(response, 1, response.size - 1)
            // The SDK decoder keeps the last of duplicate map keys; such a response is malformed (iOS rejects it).
            if (items(decoded) != items(ByteBuffer.wrap(response, 1, response.size - 1))) {
                throw BadResponseException("Duplicate map key")
            }
            // A field is an integer label at its decoded width. Any other label (0x10000000e, a text label) is an unknown
            // field and ignored, as CTAP says, never folded onto a known number such as firmwareVersion (0x0e).
            return (decoded as Map<*, *>).entries.filter { it.key is Int }.associate { (key, value) -> key as Int to value }
        }

        // NFCCTAP_MSG with keepalive polling, as the SDK's own smart card backend sends it.
        private fun nfcctap(request: ByteArray): ByteArray {
            val card = card!!
            var ins = 0x10
            var p1 = 0x80
            var data = request
            var last: Byte = 0
            while (true) {
                try {
                    return card.sendAndReceive(Apdu(0x80, ins, p1, 0x00, data))
                } catch (e: ApduException) {
                    if (e.sw != KEEPALIVE) throw e
                    ins = 0x11 // NFCCTAP_GETRESPONSE
                    p1 = 0x00
                    data = ByteArray(0)
                    val status = e.data.firstOrNull() ?: throw BadResponseException("Keepalive without status")
                    if (status != last) {
                        last = status
                        onKeepAlive(status)
                    }
                    if (state.waitForCancel(100)) p1 = 0x11 // ask the key to stop
                }
            }
        }
    }

    // YubiKit 3.3.0 reads BCNTH as the keepalive status. Read DATA before passing the unchanged report to the SDK.
    private class HidKeepaliveConnection(
        private val connection: FidoConnection,
        private val onKeepAlive: (Byte) -> Unit,
    ) : FidoConnection by connection {
        private var activeChannel: Int? = null

        override fun send(packet: ByteArray) {
            val report = ByteBuffer.wrap(packet)
            val channel = report.int
            when (report.get()) {
                CTAPHID_CBOR -> activeChannel = channel
                0x91.toByte() -> activeChannel = null // CTAPHID_CANCEL
            }
            connection.send(packet)
        }

        override fun receive(packet: ByteArray) {
            connection.receive(packet)
            val report = ByteBuffer.wrap(packet)
            if (report.int != activeChannel) return
            when (report.get()) {
                0xbb.toByte() -> if (report.short.toInt() == 1) onKeepAlive(report.get())
                CTAPHID_CBOR, 0xbf.toByte() -> activeChannel = null // response started, or CTAPHID_ERROR
            }
        }
    }
}

/**
 * The same size rules as the iOS YubikeyListLimits: canonical CBOR sizes of the request before the list, plus each
 * descriptor. Groups never exceed the key's count, ID length or message size.
 */
internal class ListLimits(private val count: Int, private val idLength: Int, private val messageSize: Int) {
    companion object {
        private fun header(n: Int) = when {
            n < 24 -> 1
            n <= 255 -> 2
            n <= 65535 -> 3
            else -> 5
        }
        private fun bytes(n: Int) = header(n) + n
        private fun text(s: String) = bytes(s.toByteArray().size)
        private fun descriptorSize(id: ByteArray) = 1 + text("id") + bytes(id.size) + text("type") + text("public-key")

        /** getAssertion before the allow list: command, map, rpId, hash and the up option. */
        val assertionSize = 2 + 3 + text(YubiKeyVerifier.RP_ID) + bytes(32) + 1 + text("up") + 1

        /** makeCredential before the exclude list. */
        fun makeSize(rpName: String, userName: String, userIdSize: Int): Int {
            val rp = 1 + text("id") + text(YubiKeyVerifier.RP_ID) + text("name") + text(rpName)
            val user = 1 + text("id") + bytes(userIdSize) + text("name") + text("displayName") + 2 * text(userName)
            val algorithms = 2 + text("alg") + 1 + text("type") + text("public-key")
            return 2 + 4 + bytes(32) + rp + user + algorithms
        }
    }

    private fun fits(id: ByteArray, requestSize: Int) =
        count > 0 && id.size <= idLength && requestSize + 2 + descriptorSize(id) <= messageSize

    /** Groups to send, in input order; LIST_LIMIT when the request or every ID cannot fit. */
    fun groups(ids: List<ByteArray>, requestSize: Int): List<List<ByteArray>> {
        if (requestSize > messageSize) throw YubiKeyError("LIST_LIMIT")
        if (ids.isEmpty()) return emptyList()
        val commandSize = maxOf(requestSize, assertionSize) // pre-flights send the same group
        val sendable = ids.filter { fits(it, commandSize) }
        if (sendable.isEmpty()) throw YubiKeyError("LIST_LIMIT")
        val groups = mutableListOf<List<ByteArray>>()
        var group = mutableListOf<ByteArray>()
        var descriptors = 0
        val base = commandSize + 1
        for (id in sendable) {
            val size = descriptorSize(id)
            val full = group.size == count || base + header(group.size + 1) + descriptors + size > messageSize
            if (group.isNotEmpty() && full) {
                groups += group
                group = mutableListOf()
                descriptors = 0
            }
            group += id
            descriptors += size
        }
        if (group.isNotEmpty()) groups += group
        return groups
    }
}

private const val GET_INFO = 0x04
private const val MAKE_CREDENTIAL = 0x01
private const val GET_ASSERTION = 0x02
private const val CTAPHID_CBOR = 0x90.toByte()
private const val KEEPALIVE = 0x9100.toShort()

// getInfo fields that CTAP 2.3 defines as unsigned integers: maxMsgSize, maxCredentialCountInList,
// maxCredentialIdLength, maxSerializedLargeBlobArray, minPINLength, firmwareVersion, maxCredBlobLength,
// maxRPIDsForSetMinPINLength, preferredPlatformUvAttempts, uvModality, remainingDiscoverableCredentials,
// uvCountSinceLastPinEntry, maxPINLength.
private val UNSIGNED_FIELDS = listOf(0x05, 0x07, 0x08, 0x0B, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x14, 0x17, 0x1D)

// FIDO SELECT or getInfo refused with one of these: the key cannot do FIDO over this connection
// (contract 11/18 late, same list as iOS). Any other status is INVALID_RESPONSE.
private val NO_FIDO2_SW = setOf(SW.FUNCTION_NOT_SUPPORTED, SW.FILE_NOT_FOUND, SW.INVALID_INSTRUCTION, SW.CLASS_NOT_SUPPORTED)

private fun descriptors(ids: List<ByteArray>) = ids.map { mapOf("id" to it, "type" to "public-key") }

// Data items in a decoded value, and in the well-formed CBOR item at [buf] (definite lengths, as the SDK decodes):
// equal unless a map lost an entry to a duplicate key. Byte-string keys stay apart in the decoded map (ByteArray
// equality is identity), so a map whose keys repeat by content is rejected here.
private fun items(value: Any?): Int = 1 + when (value) {
    is List<*> -> value.sumOf { items(it) }
    is Map<*, *> -> {
        require(value.keys.map(::byContent).toSet().size == value.size) // the same key twice
        value.entries.sumOf { items(it.key) + items(it.value) }
    }
    else -> 0
}

// A decoded value that compares by content, byte strings included.
private fun byContent(value: Any?): Any? = when (value) {
    is ByteArray -> value.toList()
    is List<*> -> value.map(::byContent)
    is Map<*, *> -> value.entries.associate { byContent(it.key) to byContent(it.value) }
    else -> value
}

private fun items(buf: ByteBuffer): Int {
    val head = buf.get().toInt() and 0xff
    val argument = when (val info = head and 0x1f) {
        in 0..23 -> info.toLong()
        24 -> buf.get().toLong() and 0xff
        25 -> buf.short.toLong() and 0xffff
        26 -> buf.int.toLong() and 0xffffffffL
        else -> buf.long
    }
    return 1 + when (head ushr 5) {
        2, 3 -> 0.also { buf.position(buf.position() + argument.toInt()) }
        4 -> (0 until argument).sumOf { items(buf) }
        5 -> (0 until 2 * argument).sumOf { items(buf) }
        else -> 0
    }
}

// A response that does not decode, or a field of the wrong CBOR type.
private fun Exception.isMalformedResponse() = this is IllegalArgumentException || this is ClassCastException ||
    this is NullPointerException || this is IndexOutOfBoundsException || this is BufferUnderflowException
