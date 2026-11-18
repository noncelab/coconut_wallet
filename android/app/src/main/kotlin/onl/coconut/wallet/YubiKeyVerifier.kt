package onl.coconut.wallet

import com.yubico.yubikit.core.fido.CtapException
import com.yubico.yubikit.core.keys.EllipticCurveValues
import com.yubico.yubikit.core.keys.PublicKeyValues
import com.yubico.yubikit.fido.webauthn.AuthenticatorData
import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.MessageDigest
import java.security.PublicKey
import java.security.Signature

/** A channel error from plan/CHANNEL-CONTRACT.md v2. Never carries key material or raw responses. */
class YubiKeyError(val code: String, val reason: String? = null, val ctap: Int? = null) : Exception(code)

/**
 * Native checks for the YubiKey lock (CHANNEL-CONTRACT v2): key support, makeCredential authData and ES256 assertions.
 * No Android APIs here, so the debug fixtures (src/debug) also run on a desktop JVM.
 */
object YubiKeyVerifier {
    const val RP_ID = "coconut.onl"
    const val COSE_SIZE = 77
    private val rpIdHash = MessageDigest.getInstance("SHA-256").digest(RP_ID.toByteArray())
    private const val FLAG_UP = 0x01
    private const val FLAG_BACKUP = 0x18 // BE | BS: a synced or syncable credential is not a hardware key.

    // The only accepted COSE key: a5 01 02 03 26 20 01 21 58 20 ‖ x ‖ 22 58 20 ‖ y (EC2, ES256, P-256).
    private val coseHead = bytes(0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20)
    private val coseMid = bytes(0x22, 0x58, 0x20)

    // P-256 (FIPS 186-4): y² = x³ − 3x + b mod p. Explicit because KeyFactory does not always check the point.
    private val p = BigInteger("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff", 16)
    private val b = BigInteger("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b", 16)

    class Credential(val id: ByteArray, val publicKeyCose: ByteArray)

    /** Contract "지원 판정" before makeCredential; null when the key may register without a PIN or built-in UV. */
    fun unsupportedReason(versions: List<String>, options: Map<String, *>): String? {
        val fido2 = versions.filter { it.startsWith("FIDO_2_") }
        // Built-in UV alone blocks only from CTAP 2.1 (FIDO_2_n with n ≥ 1, FIDO_2_1_PRE included, as iOS);
        // a 2.0 key is tried once.
        val ctap21 = fido2.any { (it.removePrefix("FIDO_2_").takeWhile(Char::isDigit).toIntOrNull() ?: 0) >= 1 }
        return when {
            fido2.isEmpty() -> "noFido2"
            options["alwaysUv"] == true -> "alwaysUv"
            (options["clientPin"] == true || (ctap21 && options["uv"] == true)) &&
                options["makeCredUvNotRqd"] != true -> "uvRequired"
            else -> null
        }
    }

    /**
     * makeCredential (③): our RP, UP=1, AT=1, BE=BS=0, a new 1–1023 byte ID (not one of [exclude]) and the canonical
     * 77-byte P-256 key. Every failure here is INVALID_RESPONSE (contract: ③ is a verification failure).
     */
    fun parseRegistration(authData: ByteArray, exclude: List<ByteArray>): Credential {
        val auth = parse(authData)
        if (auth.flags.toInt() and FLAG_UP == 0) throw invalid()
        val id = auth.attestedCredentialData?.credentialId ?: throw invalid()
        if (id.size !in 1..1023 || exclude.any { it.contentEquals(id) }) throw invalid()
        val start = 37 + 16 + 2 + id.size // rpIdHash, flags, signCount | aaguid | ID length | ID
        if (authData.size < start + COSE_SIZE) throw invalid()
        val cose = authData.copyOfRange(start, start + COSE_SIZE)
        publicKey(cose)
        return Credential(id, cose)
    }

    /**
     * getAssertion: our RP, BE=BS=0, UP=1 when [requireUp] (not for ④), and a DER ES256 signature over
     * authData ‖ hash.
     */
    fun verifyAssertion(
        authData: ByteArray,
        signature: ByteArray,
        clientDataHash: ByteArray,
        publicKeyCose: ByteArray,
        requireUp: Boolean,
    ): Long {
        val auth = parse(authData)
        if (requireUp && auth.flags.toInt() and FLAG_UP == 0) throw YubiKeyError("UP_MISSING")
        if (auth.isAt) throw invalid()
        val key = publicKey(publicKeyCose)
        val valid = try {
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(key)
                update(authData)
                update(clientDataHash)
                verify(signature)
            }
        } catch (_: Exception) {
            false
        }
        if (!valid) throw invalid()
        return auth.signCount.toLong() and 0xffffffffL
    }

    /**
     * The credential an assertion answered for, from its descriptor (response key 1): type public-key and one of the
     * [sent] IDs. The descriptor may be omitted only when exactly one ID was sent.
     */
    fun pickCredential(descriptor: Any?, sent: List<ByteArray>): ByteArray {
        if (descriptor == null) return sent.singleOrNull() ?: throw invalid()
        val fields = descriptor as? Map<*, *> ?: throw invalid()
        val id = fields["id"] as? ByteArray
        if (fields["type"] != "public-key" || id == null) throw invalid()
        return sent.firstOrNull { it.contentEquals(id) } ?: throw invalid()
    }

    /**
     * CTAP status byte → contract error, the iOS YubikeyFailure.from() table. Codes that depend on the step (0x19 at
     * makeCredential, 0x2B/0x2C at ④) are mapped by YubiKeyCeremony; elsewhere they are INTERNAL{ctap}.
     */
    fun ctapError(status: Int): YubiKeyError = when (status) {
        CtapException.ERR_KEEPALIVE_CANCEL.toInt() -> YubiKeyError("CANCELLED")
        CtapException.ERR_USER_ACTION_TIMEOUT.toInt(), CtapException.ERR_ACTION_TIMEOUT.toInt() -> YubiKeyError("TIMEOUT")
        CtapException.ERR_NO_CREDENTIALS.toInt() -> YubiKeyError("NO_MATCHING_CREDENTIAL")
        CtapException.ERR_UP_REQUIRED.toInt() -> YubiKeyError("UP_MISSING")
        CtapException.ERR_REQUEST_TOO_LARGE.toInt() -> YubiKeyError("LIST_LIMIT")
        CtapException.ERR_UNSUPPORTED_ALGORITHM.toInt() -> YubiKeyError("UNSUPPORTED_KEY", "unsupportedAlgorithm")
        CtapException.ERR_PIN_INVALID.toInt(),
        CtapException.ERR_PIN_BLOCKED.toInt(),
        CtapException.ERR_PIN_AUTH_INVALID.toInt(),
        CtapException.ERR_PIN_AUTH_BLOCKED.toInt(),
        CtapException.ERR_PIN_NOT_SET.toInt(),
        CtapException.ERR_PUAT_REQUIRED.toInt(),
        CtapException.ERR_UV_BLOCKED.toInt(),
        CtapException.ERR_UV_INVALID.toInt() -> YubiKeyError("UNSUPPORTED_KEY", "uvRequired")
        else -> YubiKeyError("INTERNAL", ctap = status)
    }

    /** The canonical 77-byte COSE key as a P-256 public key; anything else, or a point off the curve, is rejected. */
    fun publicKey(cose: ByteArray): PublicKey {
        if (cose.size != COSE_SIZE || !cose.copyOfRange(0, 10).contentEquals(coseHead) ||
            !cose.copyOfRange(42, 45).contentEquals(coseMid)
        ) {
            throw invalid()
        }
        val x = BigInteger(1, cose.copyOfRange(10, 42))
        val y = BigInteger(1, cose.copyOfRange(45, 77))
        if (x >= p || y >= p || y.pow(2).mod(p) != (x.pow(3) - x.shiftLeft(1) - x + b).mod(p)) throw invalid()
        return PublicKeyValues.Ec(EllipticCurveValues.SECP256R1, x, y).toPublicKey()
    }

    private fun parse(authData: ByteArray): AuthenticatorData {
        val auth = try {
            AuthenticatorData.parseFrom(ByteBuffer.wrap(authData))
        } catch (_: RuntimeException) {
            throw invalid()
        }
        if (!MessageDigest.isEqual(auth.rpIdHash, rpIdHash)) throw invalid()
        if (auth.flags.toInt() and FLAG_BACKUP != 0) throw invalid()
        return auth
    }

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    private fun invalid() = YubiKeyError("INVALID_RESPONSE")
}
