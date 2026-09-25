/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
package javax.security.sasl;

/**
 * Contrato SASL de Java SE adaptado para Android.
 *
 * <p>Android no incluye SASL de Java SE; el cliente SCRAM de MongoDB implementa
 * esta interfaz para autenticar mediante SCRAM-SHA-1/256.
 */
public interface SaslClient {
    String getMechanismName();

    boolean hasInitialResponse();

    byte[] evaluateChallenge(byte[] challenge) throws SaslException;

    boolean isComplete();

    byte[] unwrap(byte[] incoming, int offset, int length) throws SaslException;

    byte[] wrap(byte[] outgoing, int offset, int length) throws SaslException;

    Object getNegotiatedProperty(String propertyName);

    void dispose() throws SaslException;
}
