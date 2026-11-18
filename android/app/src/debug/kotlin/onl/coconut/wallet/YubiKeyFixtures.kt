package onl.coconut.wallet

import com.yubico.yubikit.core.Transport
import com.yubico.yubikit.core.YubiKeyConnection
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.CommandState
import com.yubico.yubikit.core.smartcard.SmartCardConnection
import com.yubico.yubikit.core.util.Callback
import com.yubico.yubikit.core.util.Result
import com.yubico.yubikit.fido.Cbor
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.Signature
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import kotlin.system.exitProcess

// Debug builds only (src/debug), no JUnit dependency (DEV-PLAN F10).
// Part 1: generated P-256 keys against YubiKeyVerifier.
// Part 2: the shared vectors test/fixtures/yubikey/ctap2-es256.json (the iOS RunnerTests input, a debug asset here) through
// YubiKeyVerifier and YubiKeyCeremony over a scripted NFC card, with the expectations of iOS YubikeyTests.swift.
// Device: channel method "debugRunFixtures". Desktop JVM: main(<path of ctap2-es256.json>) with the SDK jars.

private val rpIdHash = MessageDigest.getInstance("SHA-256").digest("coconut.onl".toByteArray())

private fun keyPair(): KeyPair =
    KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()

private fun coordinate(value: BigInteger): ByteArray = value.toByteArray().takeLast(32).toByteArray().let {
    ByteArray(32 - it.size) + it
}

private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

/** The canonical 77-byte COSE key: a5 01 02 03 26 20 01 21 58 20 ‖ x ‖ 22 58 20 ‖ y. */
private fun cose(pair: KeyPair): ByteArray {
    val point = (pair.public as ECPublicKey).w
    return bytes(0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20) + coordinate(point.affineX) +
        bytes(0x22, 0x58, 0x20) + coordinate(point.affineY)
}

private fun authData(flags: Int, count: Int = 7, rp: ByteArray = rpIdHash, attested: ByteArray = ByteArray(0)) =
    rp + byteArrayOf(flags.toByte()) + ByteBuffer.allocate(4).putInt(count).array() + attested

private fun attested(id: ByteArray, cose: ByteArray) =
    ByteArray(16) { 0x11 } + ByteBuffer.allocate(2).putShort(id.size.toShort()).array() + id + cose

private fun sign(pair: KeyPair, authData: ByteArray, hash: ByteArray): ByteArray =
    Signature.getInstance("SHA256withECDSA").run {
        initSign(pair.private)
        update(authData)
        update(hash)
        sign()
    }

/**
 * ISO 7816 card with the FIDO applet: answers SELECT, joins chained APDUs, replies from a queue, records commands.
 * [selectSw] answers SELECT (6A82 = no FIDO applet); [ctapSw], when set, answers every CTAP command (6D00 = U2F only).
 */
private class Card(replies: List<ByteArray>, private val selectSw: ByteArray = OK, private val ctapSw: ByteArray? = null) :
    SmartCardConnection, YubiKeyDevice {
    private val replies = ArrayDeque(replies)
    private var chained = ByteArray(0)
    val commands = mutableListOf<ByteArray>()
    val sent get() = commands.map { it[0].toInt() and 0xff }

    override fun sendAndReceive(apdu: ByteArray): ByteArray {
        if (apdu[1] == 0xa4.toByte()) return selectSw
        val data = if (apdu.size > 5) apdu.copyOfRange(5, 5 + (apdu[4].toInt() and 0xff)) else ByteArray(0)
        if (apdu[0].toInt() and 0x10 != 0) {
            chained += data
            return OK
        }
        commands += chained + data
        chained = ByteArray(0)
        ctapSw?.let { return it }
        return (replies.removeFirstOrNull() ?: throw IOException("card has no reply")) + OK
    }

    override fun getTransport() = Transport.NFC
    override fun isExtendedLengthApduSupported() = false
    override fun getAtr() = ByteArray(0)
    override fun close() = Unit
    override fun supportsConnection(type: Class<out YubiKeyConnection>) = type == SmartCardConnection::class.java
    override fun <T : YubiKeyConnection> openConnection(type: Class<T>): T = type.cast(this)
    override fun <T : YubiKeyConnection> requestConnection(type: Class<T>, callback: Callback<Result<T, IOException>>) =
        throw UnsupportedOperationException()

    companion object {
        val OK = bytes(0x90, 0x00)
    }
}

/** Runs every case; returns {passed, failures}. [decode]/[encode] are standard base64 (android.util on a device). */
fun runYubiKeyFixtures(vectorsJson: String, decode: (String) -> ByteArray, encode: (ByteArray) -> String): Map<String, Any> {
    val failures = mutableListOf<String>()
    var passed = 0
    fun expect(name: String, code: String? = null, reason: String? = null, block: () -> Unit) {
        val error = try {
            block()
            null
        } catch (e: YubiKeyError) {
            e
        } catch (e: Exception) {
            failures += "$name: unexpected ${e.javaClass.simpleName}"
            return
        }
        if (error?.code == code && error?.reason == reason) passed++
        else failures += "$name: expected ${code ?: "ok"}/${reason ?: "-"}, got ${error?.code ?: "ok"}/${error?.reason ?: "-"}"
    }
    fun ok(name: String, condition: () -> Boolean) = expect(name) { if (!condition()) throw YubiKeyError("CHECK") }
    val v = YubiKeyVerifier

    // ---- Part 1: generated keys ----

    // Support decision before makeCredential (contract v2 "지원 판정").
    val ctap21 = listOf("U2F_V2", "FIDO_2_0", "FIDO_2_1")
    val none = emptyMap<String, Any>()
    ok("support: U2F only") { v.unsupportedReason(listOf("U2F_V2"), none) == "noFido2" }
    ok("support: FIDO_2_1 without FIDO_2_0") { v.unsupportedReason(listOf("FIDO_2_1"), none) == null }
    ok("support: alwaysUv") { v.unsupportedReason(ctap21, mapOf("alwaysUv" to true, "makeCredUvNotRqd" to true)) == "alwaysUv" }
    ok("support: PIN set") { v.unsupportedReason(ctap21, mapOf("clientPin" to true)) == "uvRequired" }
    ok("support: PIN set on CTAP 2.0") { v.unsupportedReason(listOf("FIDO_2_0"), mapOf("clientPin" to true)) == "uvRequired" }
    ok("support: PIN set, makeCredUvNotRqd false") {
        v.unsupportedReason(ctap21, mapOf("clientPin" to true, "makeCredUvNotRqd" to false)) == "uvRequired"
    }
    ok("support: PIN set + makeCredUvNotRqd") {
        v.unsupportedReason(ctap21, mapOf("clientPin" to true, "makeCredUvNotRqd" to true)) == null
    }
    ok("support: built-in UV on 2.1") { v.unsupportedReason(ctap21, mapOf("uv" to true)) == "uvRequired" }
    ok("support: built-in UV on 2.1 PRE") {
        v.unsupportedReason(listOf("FIDO_2_0", "FIDO_2_1_PRE"), mapOf("uv" to true)) == "uvRequired"
    }
    ok("support: built-in UV on 2.0 is tried") { v.unsupportedReason(listOf("FIDO_2_0"), mapOf("uv" to true)) == null }
    ok("support: PIN supported but not set") { v.unsupportedReason(ctap21, mapOf("clientPin" to false)) == null }
    ok("support: no options") { v.unsupportedReason(listOf("FIDO_2_0"), none) == null }

    // Registration authData (③) and the up=false confirm assertion (④).
    val key = keyPair()
    val other = keyPair()
    val id = ByteArray(64) { it.toByte() }
    val keyCose = cose(key)
    val confirmHash = ByteArray(32) { 3 }
    val registration = authData(0x41, count = 4, attested = attested(id, keyCose))
    fun registerWith(cose: ByteArray, flags: Int = 0x41) =
        v.parseRegistration(authData(flags, attested = attested(id, cose)), emptyList())
    expect("register: valid") {
        val credential = v.parseRegistration(registration, emptyList())
        if (!credential.id.contentEquals(id) || !credential.publicKeyCose.contentEquals(keyCose)) throw YubiKeyError("CHECK")
        val confirm = authData(0x00, count = 5)
        val count = v.verifyAssertion(confirm, sign(key, confirm, confirmHash), confirmHash, credential.publicKeyCose, false)
        if (count != 5L) throw YubiKeyError("CHECK")
    }
    expect("register: extension data after the key") {
        val withExtensions = authData(0xc1, attested = attested(id, keyCose)) + bytes(0xa0) // ED + empty map
        if (!v.parseRegistration(withExtensions, emptyList()).publicKeyCose.contentEquals(keyCose)) throw YubiKeyError("CHECK")
    }
    expect("register: other RP", "INVALID_RESPONSE") {
        v.parseRegistration(authData(0x41, rp = ByteArray(32), attested = attested(id, keyCose)), emptyList())
    }
    expect("register: UP missing", "INVALID_RESPONSE") { registerWith(keyCose, flags = 0x40) }
    expect("register: AT missing", "INVALID_RESPONSE") { v.parseRegistration(authData(0x01), emptyList()) }
    expect("register: backup eligible", "INVALID_RESPONSE") { registerWith(keyCose, flags = 0x49) }
    expect("register: backed up", "INVALID_RESPONSE") { registerWith(keyCose, flags = 0x51) }
    expect("register: truncated COSE", "INVALID_RESPONSE") {
        v.parseRegistration(registration.copyOf(registration.size - 5), emptyList())
    }
    expect("register: trailing bytes", "INVALID_RESPONSE") { v.parseRegistration(registration + byteArrayOf(0), emptyList()) }
    expect("register: EdDSA alg", "INVALID_RESPONSE") { registerWith(keyCose.copyOf().also { it[4] = 0x27 }) }
    expect("register: P-384 curve id", "INVALID_RESPONSE") { registerWith(keyCose.copyOf().also { it[6] = 0x02 }) }
    expect("register: point off the curve", "INVALID_RESPONSE") {
        registerWith(keyCose.copyOf().also { it[76] = (it[76] + 1).toByte() })
    }
    expect("register: non-canonical key order", "INVALID_RESPONSE") {
        val reordered = bytes(0xa5, 0x03, 0x26, 0x01, 0x02, 0x20, 0x01, 0x21, 0x58, 0x20) + keyCose.copyOfRange(10, 77)
        registerWith(reordered)
    }
    expect("register: empty credential id", "INVALID_RESPONSE") {
        v.parseRegistration(authData(0x41, attested = attested(ByteArray(0), keyCose)), emptyList())
    }
    expect("register: new ID already in the exclude list", "INVALID_RESPONSE") {
        v.parseRegistration(registration, listOf(ByteArray(3), id.copyOf()))
    }

    // Authentication assertions.
    val hash = ByteArray(32) { 7 }
    val assertion = authData(0x01, count = 9)
    val signature = sign(key, assertion, hash)
    ok("assert: valid") { v.verifyAssertion(assertion, signature, hash, keyCose, true) == 9L }
    ok("assert: counter is unsigned 32-bit") {
        val data = authData(0x01, count = -1)
        v.verifyAssertion(data, sign(key, data, hash), hash, keyCose, true) == 0xffffffffL
    }
    expect("assert: UP missing", "UP_MISSING") {
        val data = authData(0x00)
        v.verifyAssertion(data, sign(key, data, hash), hash, keyCose, true)
    }
    expect("assert: other RP", "INVALID_RESPONSE") {
        val data = authData(0x01, rp = ByteArray(32))
        v.verifyAssertion(data, sign(key, data, hash), hash, keyCose, true)
    }
    expect("assert: backed up", "INVALID_RESPONSE") {
        val data = authData(0x19)
        v.verifyAssertion(data, sign(key, data, hash), hash, keyCose, true)
    }
    expect("assert: tampered signature", "INVALID_RESPONSE") {
        v.verifyAssertion(assertion, signature.copyOf().also { it[it.size - 1] = (it[it.size - 1] + 1).toByte() }, hash, keyCose, true)
    }
    expect("assert: previous challenge", "INVALID_RESPONSE") { v.verifyAssertion(assertion, signature, confirmHash, keyCose, true) }
    expect("assert: signed by another key", "INVALID_RESPONSE") {
        v.verifyAssertion(assertion, sign(other, assertion, hash), hash, keyCose, true)
    }
    expect("assert: truncated stored key", "INVALID_RESPONSE") {
        v.verifyAssertion(assertion, signature, hash, keyCose.copyOf(keyCose.size - 1), true)
    }
    expect("assert: attested data present", "INVALID_RESPONSE") {
        val data = authData(0x41, attested = attested(id, keyCose))
        v.verifyAssertion(data, sign(key, data, hash), hash, keyCose, true)
    }

    // Which credential answered: the response descriptor ("다른 ID").
    val second = ByteArray(64) { 9 }
    fun descriptor(id: ByteArray, type: Any? = "public-key") = mapOf("id" to id, "type" to type)
    ok("pick: listed id") { v.pickCredential(descriptor(second), listOf(id, second)).contentEquals(second) }
    ok("pick: omitted descriptor, one sent") { v.pickCredential(null, listOf(id)).contentEquals(id) }
    expect("pick: omitted descriptor, two sent", "INVALID_RESPONSE") { v.pickCredential(null, listOf(id, second)) }
    expect("pick: id not sent", "INVALID_RESPONSE") { v.pickCredential(descriptor(second), listOf(id)) }
    expect("pick: descriptor of another type", "INVALID_RESPONSE") { v.pickCredential(descriptor(id, "other-type"), listOf(id)) }
    expect("pick: descriptor without type", "INVALID_RESPONSE") { v.pickCredential(mapOf("id" to id), listOf(id)) }

    // CTAP status byte → contract error (iOS YubikeyFailure.from); 0x19 and 0x2B/0x2C only mean more at their step.
    for ((status, expected) in listOf(
        0x2D to Triple("CANCELLED", null, null),
        0x2F to Triple("TIMEOUT", null, null),
        0x3A to Triple("TIMEOUT", null, null),
        0x2E to Triple("NO_MATCHING_CREDENTIAL", null, null),
        0x3B to Triple("UP_MISSING", null, null),
        0x39 to Triple("LIST_LIMIT", null, null),
        0x26 to Triple("UNSUPPORTED_KEY", "unsupportedAlgorithm", null),
        0x36 to Triple("UNSUPPORTED_KEY", "uvRequired", null),
        0x35 to Triple("UNSUPPORTED_KEY", "uvRequired", null),
        0x3C to Triple("UNSUPPORTED_KEY", "uvRequired", null),
        0x19 to Triple("INTERNAL", null, 0x19),
        0x2B to Triple("INTERNAL", null, 0x2B),
        0x2C to Triple("INTERNAL", null, 0x2C),
        0x05 to Triple("INTERNAL", null, 0x05),
        0x7F to Triple("INTERNAL", null, 0x7F),
    )) {
        ok("ctap 0x%02x".format(status)) {
            v.ctapError(status).let { it.code == expected.first && it.reason == expected.second && it.ctap == expected.third }
        }
    }

    // ---- Part 2: shared vectors, as iOS RunnerTests ----

    val all = Regex("\"(\\w+)\"\\s*:\\s*\"([A-Za-z0-9+/=]*)\"").findAll(vectorsJson.substringBefore("\"getInfoChecksNote\""))
        .associate { it.groupValues[1] to decode(it.groupValues[2]) }
    fun x(name: String) = all[name] ?: throw IllegalStateException("missing vector $name")
    // getInfoResponse plus list limits (5 maxMsgSize, 7 maxCredentialCountInList, 8 maxCredentialIdLength), as iOS info().
    fun info(vararg limits: Pair<Int, Int>): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(x("getInfoResponse").copyOf().also { it[1] = (it[1] + limits.size).toByte() })
        for ((field, value) in limits.sortedBy { it.first }) {
            out.write(field)
            when {
                value < 24 -> out.write(value)
                value <= 255 -> out.write(bytes(0x18, value))
                else -> out.write(bytes(0x19, value shr 8, value and 0xff))
            }
        }
        return out.toByteArray()
    }
    val known = x("credentialId")
    val otherId = x("otherId")
    val knownCose = x("publicKeyCose")
    val otherCose = x("otherPublicKeyCose")
    val fullList = info(7 to 2)
    fun entry(id: ByteArray, cose: ByteArray) = mapOf("credentialId" to encode(id), "publicKeyCose" to encode(cose))
    val registerArgs: Map<String, Any?> = mapOf(
        "requestId" to "A", "rpId" to "coconut.onl", "timeoutMs" to 10_000, "rpName" to "Coconut Wallet",
        "userId" to encode(x("userId")), "userName" to "Coconut", "clientDataHash" to encode(x("createHash")),
        "confirmClientDataHash" to encode(x("confirmHash")), "excludeCredentialIds" to listOf(encode(otherId)),
    )
    val authArgs = registerArgs + mapOf(
        "clientDataHash" to encode(x("authHash")),
        "allow" to listOf(entry(otherId, otherCose), entry(known, knownCose)),
    )
    fun excluding(vararg ids: ByteArray) = registerArgs + ("excludeCredentialIds" to ids.map(encode))
    fun allowing(vararg keys: Pair<ByteArray, ByteArray>) = authArgs + ("allow" to keys.map { entry(it.first, it.second) })
    fun same(a: List<ByteArray>, b: List<ByteArray>) = a.size == b.size && a.zip(b).all { (p, q) -> p.contentEquals(q) }
    fun ByteArray.has(part: ByteArray) = (0..size - part.size).any { at -> part.indices.all { this[at + it] == part[it] } }

    class Run(val code: String, val reason: String?, val ctap: Int?, val result: YubiKeyCeremony.Result?, val card: Card) {
        val count get() = result?.signCount
        val up get() = card.commands.drop(1).map { it.last().toInt() and 0xff } // f4 = up:false, f5 = up:true
        override fun toString() = "$code${reason?.let { "/$it" } ?: ""}${ctap?.let { "/ctap $it" } ?: ""} sent=${card.sent}"
    }
    fun runOn(card: Card, method: String, args: Map<String, Any?>): Run {
        return try {
            val r = YubiKeyCeremony.parse(method, args, decode, encode).perform(card, CommandState()) {}
            Run("ok", null, null, r, card)
        } catch (e: YubiKeyError) {
            Run(e.code, e.reason, e.ctap, null, card)
        }
    }
    fun run(method: String, args: Map<String, Any?>, vararg replies: ByteArray) = runOn(Card(replies.toList()), method, args)
    fun channel(name: String, method: String, args: Map<String, Any?>, vararg replies: ByteArray, want: (Run) -> Boolean) =
        expect(name) { run(method, args, *replies).let { if (!want(it)) throw YubiKeyError("CHECK", it.toString()) } }

    // testGetInfoSupportMatrix
    expect("vectors: support matrix") {
        val values = listOf(null, false, true)
        val versionSets = listOf(
            listOf("U2F_V2"), listOf("FIDO_2_0"), listOf("FIDO_2_1"), listOf("FIDO_2_1_PRE"), listOf("FIDO_2_2"),
            listOf("FIDO_2_0", "FIDO_2_1"),
        )
        for (pin in values) for (uv in values) for (exempt in values) for (always in values) for (versions in versionSets) {
            val want = when {
                versions == listOf("U2F_V2") -> "noFido2"
                always == true -> "alwaysUv"
                (pin == true || (versions != listOf("FIDO_2_0") && uv == true)) && exempt != true -> "uvRequired"
                else -> null
            }
            val options = mapOf("clientPin" to pin, "uv" to uv, "makeCredUvNotRqd" to exempt, "alwaysUv" to always)
            if (v.unsupportedReason(versions, options) != want) throw YubiKeyError("CHECK", "$versions $options")
        }
    }

    // testRegistrationValidatesRpFlagsCoseAndExcludedIds
    val registered = x("registerAuthData")
    ok("vectors: registration COSE") { v.parseRegistration(registered, emptyList()).publicKeyCose.contentEquals(knownCose) }
    val coseAt = registered.size - knownCose.size
    for ((index, value) in listOf(
        0 to 0, 32 to 0x40, 32 to 0x01, 32 to 0x49, 32 to 0x51, 32 to 0x59, 54 to 0xff,
        coseAt + 2 to 1, coseAt + 4 to 0x27, coseAt + 6 to 2,
    )) {
        expect("vectors: registration byte $index = 0x%02x".format(value), "INVALID_RESPONSE") {
            v.parseRegistration(registered.copyOf().also { it[index] = value.toByte() }, emptyList())
        }
    }
    expect("vectors: registration truncated", "INVALID_RESPONSE") {
        v.parseRegistration(registered.copyOf(registered.size - 1), emptyList())
    }
    expect("vectors: registration trailing byte", "INVALID_RESPONSE") { v.parseRegistration(registered + byteArrayOf(0), emptyList()) }
    expect("vectors: registration of an excluded ID", "INVALID_RESPONSE") { v.parseRegistration(registered, listOf(known)) }
    expect("vectors: key x = 2^256 - 1", "INVALID_RESPONSE") {
        v.publicKey(knownCose.copyOf().also { it.fill(0xff.toByte(), 10, 42) })
    }
    expect("vectors: registration key (x, y + 1) off the curve", "INVALID_RESPONSE") {
        check(registered.last() == 0xf5.toByte())
        v.parseRegistration(registered.copyOf().also { it[it.size - 1] = 0xf6.toByte() }, emptyList())
    }

    // testAssertionsBindIdKeyHashAndPresence: the answering ID picks the key, which must verify.
    fun assertionFor(
        data: ByteArray,
        id: ByteArray?,
        sig: ByteArray,
        hash: ByteArray,
        keys: List<Pair<ByteArray, ByteArray>>,
        up: Boolean = true,
    ): ByteArray {
        val picked = v.pickCredential(id?.let { descriptor(it) }, keys.map { it.first })
        v.verifyAssertion(data, sig, hash, keys.first { it.first.contentEquals(picked) }.second, up)
        return picked
    }
    val keyEntry = known to knownCose
    val otherEntry = otherId to otherCose
    ok("vectors: allow-list selection") {
        assertionFor(x("authData"), known, x("authSignature"), x("authHash"), listOf(otherEntry, keyEntry)).contentEquals(known)
    }
    ok("vectors: same-key confirmation") {
        assertionFor(x("confirmAuthData"), null, x("confirmSignature"), x("confirmHash"), listOf(keyEntry), up = false)
            .contentEquals(known)
    }
    expect("vectors: presence required", "UP_MISSING") {
        assertionFor(x("confirmAuthData"), null, x("confirmSignature"), x("confirmHash"), listOf(keyEntry))
    }
    expect("vectors: omitted ID, two sent", "INVALID_RESPONSE") {
        assertionFor(x("authData"), null, x("authSignature"), x("authHash"), listOf(otherEntry, keyEntry))
    }
    expect("vectors: answer claims the other ID", "INVALID_RESPONSE") {
        assertionFor(x("authData"), otherId, x("authSignature"), x("authHash"), listOf(otherEntry, keyEntry))
    }
    expect("vectors: ID not sent", "INVALID_RESPONSE") {
        assertionFor(x("authData"), bytes(99), x("authSignature"), x("authHash"), listOf(keyEntry))
    }
    expect("vectors: fresh challenge", "INVALID_RESPONSE") {
        assertionFor(x("authData"), known, x("authSignature"), x("confirmHash"), listOf(keyEntry))
    }
    expect("vectors: truncated signature", "INVALID_RESPONSE") {
        assertionFor(x("authData"), known, x("authSignature").let { it.copyOf(it.size - 1) }, x("authHash"), listOf(keyEntry))
    }

    // testInvalidChannelInputsAreRejected (+ duplicate exclude IDs, as Dart and iOS)
    for ((field, value) in listOf(
        "rpId" to "example.invalid", "userId" to "AQ==", "clientDataHash" to "not base64",
        "confirmClientDataHash" to encode(x("createHash")), "timeoutMs" to 0, "timeoutMs" to true,
        "excludeCredentialIds" to listOf("AB=="), "excludeCredentialIds" to listOf(encode(otherId), encode(otherId)),
    )) {
        ok("vectors: invalid $field $value") {
            runCatching { YubiKeyCeremony.parse("register", registerArgs + (field to value), decode, encode) }.isFailure
        }
    }
    ok("vectors: invalid duplicate allow") {
        runCatching { YubiKeyCeremony.parse("authenticate", allowing(keyEntry, keyEntry), decode, encode) }.isFailure
    }

    // testRegisterSendsGetInfoMakeAndSilentAssertionOnOneConnection
    channel("vectors: register = getInfo, makeCredential, up=false assertion", "register", registerArgs,
        x("getInfoResponse"), x("makeResponse"), x("confirmResponse")) {
        it.count == 4L && it.result!!.credentialId.contentEquals(known) && it.result.publicKeyCose.contentEquals(knownCose) &&
            same(it.card.commands, listOf(x("getInfoRequest"), x("makeRequest"), x("confirmRequest")))
    }
    // CTAP 2.3 lets makeCredential omit attStmt; the lock never reads it.
    @Suppress("UNCHECKED_CAST")
    val withoutAttStmt = x("makeResponse").let { raw ->
        bytes(0) + Cbor.encode((Cbor.decode(raw, 1, raw.size - 1) as Map<Int, Any?>).filterKeys { it != 3 })
    }
    channel("vectors: makeCredential without attStmt registers", "register", registerArgs,
        x("getInfoResponse"), withoutAttStmt, x("confirmResponse")) { it.count == 4L }
    // fmt stays required (CTAP 2.3 §6.1): no ④ without it.
    @Suppress("UNCHECKED_CAST")
    val withoutFmt = x("makeResponse").let { raw ->
        bytes(0) + Cbor.encode((Cbor.decode(raw, 1, raw.size - 1) as Map<Int, Any?>).filterKeys { it != 1 })
    }
    channel("vectors: makeCredential without fmt is INVALID_RESPONSE", "register", registerArgs,
        x("getInfoResponse"), withoutFmt) { it.code == "INVALID_RESPONSE" && it.card.sent == listOf(4, 1) }

    // Contract "getInfo 값 검사": the table cases of the shared file, the same names and results on iOS.
    val row = Regex(
        "\"name\"\\s*:\\s*\"([^\"]+)\"\\s*,\\s*" +
            "\"getInfo\"\\s*:\\s*\"([^\"]+)\"\\s*,\\s*" +
            "\"register\"\\s*:\\s*\"([^\"]+)\"",
    )
    val checks = row.findAll(vectorsJson).map { Triple(it.groupValues[1], decode(it.groupValues[2]), it.groupValues[3]) }.toList()
    ok("vectors: getInfo table cases (${checks.size})") { checks.size == 27 }
    for ((name, getInfo, want) in checks) {
        val replies = if (want == "ok") arrayOf(getInfo, x("makeResponse"), x("confirmResponse")) else arrayOf(getInfo)
        channel("vectors: $name -> $want", "register", registerArgs, *replies) {
            val got = if (it.code == "ok") "ok" else it.code + (it.reason?.let { reason -> "{$reason}" } ?: "")
            got == want && if (want == "ok") it.count == 4L else it.card.commands.size == 1
        }
    }

    // testGetInfoAcceptsOmittedOptionsAndRejectsMalformedFields: what the table leaves out (empty options, an unknown
    // field holding null, broken framing)
    val required = bytes(1, 0x81, 0x68) + "FIDO_2_0".toByteArray() + bytes(3, 0x50) + x("userId")
    for ((label, fields) in listOf(
        "options empty" to bytes(0xa3) + required + bytes(4, 0xa0),
        "an unknown field holding null" to bytes(0xa3) + required + bytes(0x18, 0x40, 0x82, 0xa1, 1, 0xf6, 0x40),
    )) {
        channel("vectors: getInfo with $label registers", "register", registerArgs,
            bytes(0) + fields, x("makeResponse"), x("confirmResponse")) {
            it.count == 4L && it.card.commands.first().contentEquals(x("getInfoRequest"))
        }
    }
    for ((label, fields) in listOf(
        "a missing last byte" to (bytes(0xa2) + required).let { it.copyOf(it.size - 1) },
        "a trailing item" to bytes(0xa2) + required + bytes(0xf6),
    )) {
        channel("vectors: getInfo with $label is INVALID_RESPONSE", "register", registerArgs, bytes(0) + fields) {
            it.code == "INVALID_RESPONSE" && it.card.commands.size == 1
        }
    }

    // Contract (11/18): a key that cannot do FIDO over this connection is UNSUPPORTED_KEY{noFido2} for register and
    // authenticate alike; NO_MATCHING_CREDENTIAL only when a FIDO lookup found no match.
    for (method in listOf("register", "authenticate")) for ((label, card) in listOf(
        "FIDO applet off (SELECT 6A82)" to Card(emptyList(), selectSw = bytes(0x6a, 0x82)),
        "U2F-only applet (getInfo SW 6D00)" to Card(emptyList(), ctapSw = bytes(0x6d, 0x00)),
        "getInfo not supported (CTAP 0x01)" to Card(listOf(bytes(0x01))),
        "U2F-only versions" to Card(listOf(x("noFido2Info"))),
    )) {
        expect("vectors: $method, $label -> UNSUPPORTED_KEY{noFido2}") {
            val r = runOn(card, method, if (method == "register") registerArgs else authArgs)
            val ok = r.code == "UNSUPPORTED_KEY" && r.reason == "noFido2" && r.card.commands.size <= 1
            if (!ok) throw YubiKeyError("CHECK", r.toString())
        }
    }
    channel("vectors: authenticate, a FIDO2 key without the credential -> NO_MATCHING_CREDENTIAL", "authenticate", authArgs,
        fullList, bytes(0x2e)) { it.code == "NO_MATCHING_CREDENTIAL" && it.card.sent == listOf(4, 2) }

    // testUnsupportedKeysStopBeforeMakeCredential
    for ((info, reason) in listOf("noFido2Info" to "noFido2", "alwaysUvInfo" to "alwaysUv")) {
        channel("vectors: $info stops after getInfo", "register", registerArgs, x(info)) {
            it.code == "UNSUPPORTED_KEY" && it.reason == reason && it.card.commands.size == 1
        }
    }
    for (info in listOf("uvExemptInfo", "uvRequiredInfo")) {
        channel("vectors: $info registers", "register", registerArgs, x(info), x("makeResponse"), x("confirmResponse")) {
            it.result?.publicKeyCose?.contentEquals(knownCose) == true
        }
    }

    // testAuthenticationSendsFullAllowListAndRequiresTouch
    channel("vectors: authenticate = getInfo, full allow list with up=true", "authenticate", authArgs, fullList, x("authResponse")) {
        it.count == 9L && same(it.card.commands, listOf(x("getInfoRequest"), x("authRequest")))
    }
    channel("vectors: counter 0xffffffff", "authenticate", authArgs, fullList, x("maxCountResponse")) { it.count == 0xffffffffL }
    val otherType = x("authResponse").copyOf().also { raw ->
        val type = "public-key".toByteArray()
        "other-type".toByteArray().copyInto(raw, (0..raw.size - type.size).first { i -> type.indices.all { raw[i + it] == type[it] } })
    }
    channel("vectors: descriptor of another type", "authenticate", authArgs, fullList, otherType) { it.code == "INVALID_RESPONSE" }

    // testRegistrationNeverSucceedsWithoutConfirmationSignature
    channel("vectors: confirmation signed by another credential", "register", registerArgs,
        x("getInfoResponse"), x("makeResponse"), x("authResponse")) { it.code == "INVALID_RESPONSE" }

    // testListCountAndMessageSizeUseSilentPreflightBeforePresence
    for (info in listOf(x("getInfoResponse"), info(7 to 8, 5 to x("confirmRequest").size))) {
        channel("vectors: allow pre-flight per group (${info.size}B getInfo)", "authenticate", authArgs,
            info, bytes(0x2e), x("confirmResponse"), x("authResponse")) {
            it.result?.credentialId?.contentEquals(known) == true && it.card.sent == listOf(4, 2, 2, 2) &&
                it.up == listOf(0xf4, 0xf4, 0xf5) && !it.card.commands[3].has(otherId)
        }
    }
    val longId = ByteArray(40) { 9 }
    for (limit in listOf(info(8 to 4), info(5 to x("confirmRequest").size))) {
        channel("vectors: an ID too long for the key is skipped (${limit.size}B getInfo)", "authenticate",
            allowing(longId to otherCose, keyEntry), limit, x("authResponse")) {
            it.result?.credentialId?.contentEquals(known) == true
        }
    }
    val unsendable = listOf(
        "count 0" to info(7 to 0), "ID length 1" to info(8 to 1), "small maxMsgSize" to info(5 to x("confirmRequest").size - 3),
    )
    for ((limit, info) in unsendable) {
        channel("vectors: nothing sendable is LIST_LIMIT ($limit)", "authenticate", authArgs, info) {
            it.code == "LIST_LIMIT" && it.card.commands.size == 1
        }
    }

    // testExcludePreflightAndRegistrationAreNeverRepeated
    channel("vectors: exclude pre-flight finds the registered key", "register", excluding(otherId, known),
        x("getInfoResponse"), bytes(0x2e), x("confirmResponse"), bytes(0x19)) {
        it.code == "ALREADY_REGISTERED" && it.card.sent == listOf(4, 2, 2, 1) && !it.card.commands.last().has(otherId)
    }
    channel("vectors: exclude pre-flight without a match registers once", "register", excluding(otherId, bytes(7, 8)),
        x("getInfoResponse"), bytes(0x2e), bytes(0x2e), x("makeResponse"), x("confirmResponse")) {
        it.count == 4L && it.card.sent == listOf(4, 2, 2, 1, 2)
    }
    for (size in listOf(x("makeRequest").size - 1, x("makeRequest").size)) {
        channel("vectors: maxMsgSize $size for makeCredential", "register", registerArgs,
            info(5 to size), x("makeResponse"), x("confirmResponse")) {
            if (size < x("makeRequest").size) it.code == "LIST_LIMIT" else it.count == 4L
        }
    }

    // testExcludeKeepsFittingIdsAndRejectsAnEntirelyUnsendableList
    for (limit in listOf(info(8 to 4), info(5 to x("makeRequest").size))) {
        channel("vectors: exclude keeps the IDs that fit (${limit.size}B getInfo)", "register",
            excluding(ByteArray(256) { 7 }, otherId), limit, x("makeResponse"), x("confirmResponse")) {
            it.count == 4L && it.card.commands[1].contentEquals(x("makeRequest"))
        }
    }
    channel("vectors: exclude with no ID that fits is LIST_LIMIT", "register",
        excluding(ByteArray(256) { 7 }, otherId), info(8 to 1)) {
        it.code == "LIST_LIMIT"
    }

    // testRejectedGroupsSplitAndRemainingAllowAndExcludeIdsAreTried
    val three = listOf(bytes(0x31), bytes(0x32), known)
    channel("vectors: 0x39 group split, remaining allow IDs tried", "authenticate",
        allowing(*three.map { it to knownCose }.toTypedArray()),
        fullList, bytes(0x39), bytes(0x39), bytes(0x2e), x("confirmResponse"), x("authResponse")) {
        it.result?.credentialId?.contentEquals(known) == true && it.card.sent == listOf(4, 2, 2, 2, 2, 2) &&
            it.up.take(4) == listOf(0xf4, 0xf4, 0xf4, 0xf4) && it.card.commands[4].has(known)
    }
    channel("vectors: 0x39 group split, remaining exclude IDs tried", "register", excluding(*three.toTypedArray()),
        fullList, bytes(0x39), bytes(0x39), bytes(0x2e), x("confirmResponse"), bytes(0x19)) {
        it.code == "ALREADY_REGISTERED" && it.card.sent == listOf(4, 2, 2, 2, 2, 1) && it.card.commands[4].has(known)
    }

    // testListLimitRequiresEveryCandidateToBeUnsendable
    for (method in listOf("register", "authenticate")) {
        val exclude = "excludeCredentialIds" to listOf(otherId, bytes(8)).map(encode)
        val args = (if (method == "register") registerArgs else authArgs) + exclude
        for (allRejected in listOf(true, false)) {
            val replies = mutableListOf(x("getInfoResponse"), bytes(0x39), bytes(if (allRejected) 0x39 else 0x2e))
            if (method == "register" && !allRejected) replies += listOf(x("makeResponse"), x("confirmResponse"))
            val name = "vectors: $method, ${if (allRejected) "every ID refused" else "one ID sendable"}"
            channel(name, method, args, *replies.toTypedArray()) {
                val code = when {
                    allRejected -> it.code == "LIST_LIMIT"
                    method == "authenticate" -> it.code == "NO_MATCHING_CREDENTIAL"
                    else -> it.count == 4L
                }
                val makes = if (method == "register" && !allRejected) 1 else 0
                code && it.card.sent.count { c -> c == 1 } == makes && it.card.commands.size >= 3
            }
        }
    }

    // testReportedListCapacityCanExceedWhatTheKeyAccepts
    channel("vectors: 0x39 on the only allow group", "authenticate", authArgs,
        fullList, bytes(0x39), bytes(0x2e), x("confirmResponse"), x("authResponse")) {
        it.count == 9L && it.card.sent == listOf(4, 2, 2, 2, 2) && it.up == listOf(0xf5, 0xf4, 0xf4, 0xf5)
    }
    channel("vectors: 0x39 on the only exclude group", "register", excluding(otherId, known),
        fullList, bytes(0x39), bytes(0x2e), x("confirmResponse"), bytes(0x19)) {
        it.code == "ALREADY_REGISTERED" && it.card.sent == listOf(4, 2, 2, 2, 1)
    }

    // An exclude pre-flight (up=false) refused as an option error: the key cannot do ④ either, so no makeCredential.
    for (status in listOf(0x2b, 0x2c)) for ((groups, info) in listOf("one group" to fullList, "two groups" to x("getInfoResponse"))) {
        channel("vectors: exclude pre-flight refused with 0x%02x (%s)".format(status, groups), "register",
            excluding(otherId, known), info, bytes(status)) {
            it.code == "UNSUPPORTED_KEY" && it.reason == "confirmFailed" && it.card.sent == listOf(4, 2)
        }
    }

    // CBOR array header: 23 descriptors take a one-byte header, 24 a two-byte one (one-byte IDs, 22 bytes each).
    val oneByteIds = (1..24).map { bytes(it) to knownCose }
    channel("vectors: 23 descriptors fill a 564-byte getAssertion exactly", "authenticate",
        allowing(*oneByteIds.take(23).toTypedArray()), info(7 to 30, 5 to 564), bytes(0x2e)) {
        it.code == "NO_MATCHING_CREDENTIAL" && it.card.sent == listOf(4, 2) && it.card.commands[1].size == 564
    }
    channel("vectors: a 24th descriptor needs the two-byte header (587 > 586)", "authenticate",
        allowing(*oneByteIds.toTypedArray()), info(7 to 30, 5 to 586), bytes(0x2e), bytes(0x2e)) {
        it.code == "NO_MATCHING_CREDENTIAL" && it.card.sent == listOf(4, 2, 2) && it.card.commands[1].size == 564
    }

    // testFreshlySignedAuthenticationWithoutPresenceIsRejected
    expect("vectors: freshly signed assertion without UP", "UP_MISSING") {
        val fresh = keyPair()
        val challenge = ByteArray(32).also { SecureRandom().nextBytes(it) }
        val data = rpIdHash + bytes(0, 0, 0, 0, 1)
        val sig = sign(fresh, data, challenge)
        val response = bytes(0, 0xa2, 2, 0x58, 37) + data + bytes(3, 0x58, sig.size) + sig
        val args = allowing(known to cose(fresh)) + ("clientDataHash" to encode(challenge))
        val r = run("authenticate", args, x("getInfoResponse"), response)
        if (r.code != "ok") throw YubiKeyError(r.code, r.reason)
    }

    // testCtapFailuresAreContextualAndDoNotLeakPayloads
    for ((method, replies, want) in listOf(
        Triple("register", listOf(bytes(0x01)), "UNSUPPORTED_KEY/noFido2"),
        Triple("register", listOf(bytes(0x27)), "INVALID_RESPONSE"),
        Triple("authenticate", listOf(bytes(0x01)), "UNSUPPORTED_KEY/noFido2"),
        Triple("register", listOf(bytes(0, 0xff)), "INVALID_RESPONSE"),
        Triple("authenticate", listOf(x("noFido2Info")), "UNSUPPORTED_KEY/noFido2"),
        Triple("register", listOf(x("getInfoResponse"), bytes(0x26)), "UNSUPPORTED_KEY/unsupportedAlgorithm"),
        Triple("register", listOf(x("uvRequiredInfo"), bytes(0x36)), "UNSUPPORTED_KEY/uvRequired"),
        Triple("register", listOf(x("getInfoResponse"), x("makeResponse"), bytes(0x2b)), "UNSUPPORTED_KEY/confirmFailed"),
        Triple("register", listOf(x("getInfoResponse"), x("makeResponse"), bytes(0x2c)), "UNSUPPORTED_KEY/confirmFailed"),
        Triple("authenticate", listOf(fullList, bytes(0x35)), "UNSUPPORTED_KEY/uvRequired"),
        Triple("authenticate", listOf(fullList, bytes(0x3b)), "UP_MISSING"),
        Triple("authenticate", listOf(fullList, bytes(0x2f)), "TIMEOUT"),
        Triple("authenticate", listOf(fullList, bytes(0x3a)), "TIMEOUT"),
        Triple("authenticate", listOf(fullList, bytes(0xf2)), "INTERNAL/ctap 242"),
        Triple("authenticate", listOf(fullList, bytes(0x06)), "INTERNAL/ctap 6"),
        Triple("authenticate", listOf(fullList, bytes(0x05)), "INTERNAL/ctap 5"),
        Triple("authenticate", listOf(fullList, bytes(0x11)), "INTERNAL/ctap 17"),
        Triple("authenticate", listOf(fullList, bytes(0x19)), "INTERNAL/ctap 25"),
        Triple("authenticate", listOf(x("getInfoResponse"), bytes(0x39), bytes(0x39)), "LIST_LIMIT"),
    )) {
        val label = replies.joinToString("+") { if (it.size == 1) "%02x".format(it[0]) else "${it.size}B" }
        val args = if (method == "register") registerArgs else authArgs
        channel("vectors: $method $label -> $want", method, args, *replies.toTypedArray()) {
            it.toString().substringBefore(" sent=") == want
        }
    }

    return mapOf("passed" to passed, "failures" to failures)
}

fun main(args: Array<String>) {
    val json = File(args.getOrElse(0) { "test/fixtures/yubikey/ctap2-es256.json" }).readText()
    val result = runYubiKeyFixtures(json, java.util.Base64.getDecoder()::decode, java.util.Base64.getEncoder()::encodeToString)
    val failures = result["failures"] as List<*>
    failures.forEach { println("FAIL $it") }
    println("YubiKey fixtures: ${result["passed"]} passed, ${failures.size} failed")
    if (failures.isNotEmpty()) exitProcess(1)
}
