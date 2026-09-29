package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

import java.sql.SQLException;

public class ErrorsTest {
    @Test
    public void postgresNotNullViolationIsExplainedAndKeepsServerDetail() {
        SQLException error = new SQLException(
                "ERROR: null value in column \"id\" of relation \"notas\" violates not-null constraint", "23502");
        String message = DirectErrors.friendlyMessage(error);
        assertTrue(message.startsWith("Falta un valor obligatorio"));
        assertTrue(message.contains("Detalle del servidor: ERROR: null value in column \"id\""));
    }

    @Test
    public void mysqlCodesMapToTheSameExplanations() {
        assertTrue(DirectErrors.constraintHint(
                new SQLException("Column 'id' cannot be null", "23000", 1048)).startsWith("Falta un valor"));
        assertTrue(DirectErrors.constraintHint(
                new SQLException("Field 'id' doesn't have a default value", "HY000", 1364)).startsWith("Falta un valor"));
        assertTrue(DirectErrors.constraintHint(
                new SQLException("Duplicate entry '1' for key 'PRIMARY'", "23000", 1062)).startsWith("Ya existe"));
        assertTrue(DirectErrors.constraintHint(
                new SQLException("Cannot add or update a child row", "23000", 1452)).contains("clave foránea"));
        assertTrue(DirectErrors.constraintHint(
                new SQLException("Check constraint 'c' is violated.", "HY000", 3819)).contains("CHECK"));
    }

    @Test
    public void wrappedCausesAreFoundAndOtherErrorsAreUnchanged() {
        RuntimeException wrapped = new RuntimeException("El cambio 1 falló",
                new SQLException("duplicate key value violates unique constraint", "23505"));
        assertTrue(DirectErrors.friendlyMessage(wrapped).startsWith("Ya existe una fila"));
        SQLException syntax = new SQLException("syntax error at or near \"SELEC\"", "42601");
        assertNull(DirectErrors.constraintHint(syntax));
        assertEquals("syntax error at or near \"SELEC\"", DirectErrors.friendlyMessage(syntax));
    }

    @Test
    public void missingPrivilegesAreExplainedForBothEngines() {
        assertTrue(DirectErrors.friendlyMessage(new SQLException(
                "must be a member of the role whose process is being terminated", "42501"))
                .startsWith("Tu usuario no tiene permiso"));
        for (int code : new int[]{1142, 1143, 1227, 1044, 1095}) {
            assertTrue(DirectErrors.constraintHint(new SQLException("denied", "42000", code))
                    .startsWith("Tu usuario no tiene permiso"));
        }
        assertTrue(DirectJdbcDiagnostics.isPrivilegeError(new SQLException("denied", "42000", 1142)));
        assertTrue(DirectJdbcDiagnostics.isPrivilegeError(new SQLException("PROCESS", "42000", 1227)));
        assertFalse(DirectJdbcDiagnostics.isPrivilegeError(new SQLException("syntax", "42000", 1064)));
    }

    @Test
    public void postgresInterruptCastsThePidAndMariaDbOptionsAreHidden() {
        assertEquals("SELECT pg_cancel_backend(CAST(? AS integer))",
                DirectJdbcDiagnostics.postgresInterruptSql("cancel"));
        assertEquals("SELECT pg_terminate_backend(CAST(? AS integer))",
                DirectJdbcDiagnostics.postgresInterruptSql("terminate"));
        assertEquals("SELECT SLEEP(20)", DirectJdbcDiagnostics.withoutStatementOptions(
                "SET STATEMENT max_statement_time=60, SQL_SELECT_LIMIT=11 FOR SELECT SLEEP(20)"));
        assertEquals("UPDATE t SET n = 2", DirectJdbcDiagnostics.withoutStatementOptions(
                "set statement max_statement_time=60 for\nUPDATE t SET n = 2"));
        assertEquals("SELECT 'SET STATEMENT x FOR y'", DirectJdbcDiagnostics.withoutStatementOptions(
                "SELECT 'SET STATEMENT x FOR y'"));
    }

    @Test
    public void sqlServerErrorNumbersAreExplained() {
        assertTrue(DirectErrors.constraintHint(new SQLException(
                "Cannot insert the value NULL into column 'producto'", "23000", 515)).startsWith("Falta un valor"));
        assertTrue(DirectErrors.constraintHint(new SQLException(
                "Violation of PRIMARY KEY constraint", "23000", 2627)).startsWith("Ya existe"));
        assertTrue(DirectErrors.constraintHint(new SQLException(
                "The INSERT statement conflicted with the FOREIGN KEY constraint", "23000", 547)).contains("clave foránea"));
        assertTrue(DirectErrors.constraintHint(new SQLException(
                "The INSERT statement conflicted with the CHECK constraint", "23000", 547)).contains("CHECK"));
        assertTrue(DirectErrors.constraintHint(new SQLException(
                "User does not have permission to use the KILL statement.", "S0001", 6102)).startsWith("Tu usuario no tiene permiso"));
    }

    @Test
    public void aChangedSshHostKeyIsExplained() {
        RuntimeException error = new RuntimeException("El intento de conexión falló",
                new Exception("HostKey has been changed: [127.0.0.1]:52222"));
        assertTrue(DirectErrors.friendlyMessage(error)
                .startsWith("La clave del servidor SSH no coincide con la huella guardada"));
    }
}
