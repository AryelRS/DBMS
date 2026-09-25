package dev.aryel.dbms.database;

import com.jcraft.jsch.JSch;
import com.jcraft.jsch.KeyPair;

import org.json.JSONObject;
import org.junit.Test;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;

import static org.junit.Assert.*;

/** Claves generadas en el dispositivo: la pública se comparte, la privada nunca sale. */
public class SshKeyGenerationTest {
    private static JSONObject generated(int type, int size) throws Exception {
        KeyPair pair = KeyPair.genKeyPair(new JSch(), type, size);
        ByteArrayOutputStream privateKey = new ByteArrayOutputStream();
        pair.writeOpenSSHv1PrivateKey(privateKey, null);
        pair.dispose();
        String pem = new String(privateKey.toByteArray(), StandardCharsets.UTF_8);
        DirectSshKeyStore.KeyMetadata metadata = DirectSshKeyStore.inspect(pem, "");
        return new JSONObject().put("id", "k").put("name", "Portátil de Ana")
                .put("privateKey", pem).put("keyType", metadata.keyType)
                .put("fingerprint", metadata.fingerprint).put("generated", true)
                .put("comment", DirectSshKeyStore.comment("Portátil de Ana"));
    }

    @Test
    public void ed25519AndRsaKeysExposeOnlyThePublicPart() throws Exception {
        for (int[] spec : new int[][]{{KeyPair.ED25519, 256}, {KeyPair.RSA, 3072}}) {
            JSONObject key = generated(spec[0], spec[1]);
            String summary = DirectSshKeyStore.summary(key).toString();
            assertFalse(summary.contains("PRIVATE KEY"));
            assertFalse(summary.contains("privateKey\""));
            String publicKey = DirectSshKeyStore.publicKeyLine(key);
            assertTrue(publicKey, publicKey.matches("(ssh-ed25519|ssh-rsa) [A-Za-z0-9+/=]+ dbms-Port-til-de-Ana-\\d{8}"));
            assertEquals(DirectSshKeyStore.TUNNEL_ONLY_OPTIONS + " " + publicKey,
                    DirectSshKeyStore.summary(key).getString("authorizedKeysLine"));
        }
    }

    @Test
    public void installerCommandIsIdempotentAndRejectsInjection() {
        String line = DirectSshKeyStore.TUNNEL_ONLY_OPTIONS + " ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA== dbms-a-20260925";
        String install = DirectSshKeyInstaller.command(line, false);
        assertTrue(install.contains("grep -qxF '" + line + "'"));
        assertTrue(install.contains("umask 077"));
        String remove = DirectSshKeyInstaller.command(line, true);
        assertTrue(remove.contains("grep -vF 'AAAAC3NzaC1lZDI1NTE5AAAAIA=='"));
        assertThrows(IllegalArgumentException.class, () -> DirectSshKeyInstaller.command(
                "ssh-ed25519 AAAA x'; rm -rf ~; echo '", false));
        assertThrows(IllegalArgumentException.class, () -> DirectSshKeyInstaller.command(
                "ssh-ed25519 AAAA x\nssh-rsa BBBB y", false));
        assertThrows(IllegalArgumentException.class, () -> DirectSshKeyInstaller.command("", false));
    }

    @Test
    public void installerRequiresPasswordJumpWithPinnedFingerprint() throws Exception {
        String line = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA== dbms-a-20260925";
        JSONObject keyJump = new JSONObject().put("authMethod", "private-key")
                .put("hostKeyFingerprint", "SHA256:x");
        assertThrows(IllegalArgumentException.class, () -> DirectSshKeyInstaller.apply(keyJump, line, false, 1000));
        JSONObject unpinned = new JSONObject().put("authMethod", "password").put("host", "h").put("username", "u");
        assertThrows(IllegalArgumentException.class, () -> DirectSshKeyInstaller.apply(unpinned, line, false, 1000));
    }
}
