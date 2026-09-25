package dev.aryel.dbms.database;

import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.SocketAddress;

import javax.net.SocketFactory;

/**
 * Fábrica de sockets para la prueba de conexión. pgJDBC y MariaDB Connector/J
 * la instancian por nombre ({@code socketFactory}) y abren con ella su propio
 * socket TCP, de modo que el diagnóstico observa la conexión real del
 * controlador sin abrir conexiones adicionales al servidor.
 *
 * <p>La traza se hereda entre hilos porque pgJDBC conecta en un hilo propio
 * cuando existe un tiempo de espera de inicio de sesión.</p>
 */
public final class DirectTraceSocketFactory extends SocketFactory {
    /** Observaciones de red de una prueba; no contiene credenciales. */
    static final class Trace {
        volatile int attempts;
        volatile boolean tcpOpened;
        volatile String remote = "";
        volatile long connectMs = -1;
        volatile String tcpError = "";
        volatile String tunnel = "";
        volatile String tunnelError = "";
        volatile String sshHostKey = "";
    }

    private static final InheritableThreadLocal<Trace> CURRENT = new InheritableThreadLocal<>();

    public DirectTraceSocketFactory() {}

    static void begin(Trace trace) { CURRENT.set(trace); }

    static void end() { CURRENT.remove(); }

    /** Anota un evento del túnel SSH/HTTP cuando hay una prueba en curso. */
    static void noteTunnel(String message) {
        Trace trace = CURRENT.get();
        if (trace != null) trace.tunnel = message;
    }

    static void noteTunnelError(String message) {
        Trace trace = CURRENT.get();
        if (trace != null) trace.tunnelError = message;
    }

    static void noteSshHostKey(String fingerprint) {
        Trace trace = CURRENT.get();
        if (trace != null) trace.sshHostKey = fingerprint;
    }

    @Override
    public Socket createSocket() {
        return new TracingSocket(CURRENT.get());
    }

    @Override
    public Socket createSocket(String host, int port) throws IOException {
        Socket socket = createSocket();
        socket.connect(new InetSocketAddress(host, port));
        return socket;
    }

    @Override
    public Socket createSocket(String host, int port, InetAddress localHost, int localPort) throws IOException {
        Socket socket = createSocket();
        socket.bind(new InetSocketAddress(localHost, localPort));
        socket.connect(new InetSocketAddress(host, port));
        return socket;
    }

    @Override
    public Socket createSocket(InetAddress host, int port) throws IOException {
        Socket socket = createSocket();
        socket.connect(new InetSocketAddress(host, port));
        return socket;
    }

    @Override
    public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort) throws IOException {
        Socket socket = createSocket();
        socket.bind(new InetSocketAddress(localAddress, localPort));
        socket.connect(new InetSocketAddress(address, port));
        return socket;
    }

    private static final class TracingSocket extends Socket {
        private final Trace trace;

        TracingSocket(Trace trace) {
            this.trace = trace;
        }

        @Override
        public void connect(SocketAddress endpoint, int timeout) throws IOException {
            if (trace == null) {
                super.connect(endpoint, timeout);
                return;
            }
            String target = describe(endpoint);
            long started = System.nanoTime();
            trace.attempts++;
            trace.remote = target;
            try {
                super.connect(endpoint, timeout);
                trace.tcpOpened = true;
                trace.tcpError = "";
            } catch (IOException error) {
                trace.tcpError = error.getClass().getSimpleName() + ": "
                        + DirectErrors.redact(error.getMessage());
                throw error;
            } finally {
                trace.connectMs = (System.nanoTime() - started) / 1_000_000;
            }
        }

        private static String describe(SocketAddress endpoint) {
            if (!(endpoint instanceof InetSocketAddress)) return String.valueOf(endpoint);
            InetSocketAddress address = (InetSocketAddress) endpoint;
            String host = address.isUnresolved() || address.getAddress() == null
                    ? address.getHostString() : address.getAddress().getHostAddress();
            return host + ":" + address.getPort();
        }
    }
}
