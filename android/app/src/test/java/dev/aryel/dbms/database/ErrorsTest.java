package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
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
}
