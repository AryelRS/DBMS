package dev.aryel.dbms.database;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;

import java.sql.DatabaseMetaData;

/** Formatos comprobados en MySQL 8.4.11 y MariaDB 11.4 (information_schema.COLUMNS). */
public class ColumnDetailsTest {
    @Test
    public void mysqlLiteralDefaultsAreQuotedAndEscaped() {
        assertNull(DirectJdbcColumnDetails.mysqlDefaultSql(false, null, ""));
        assertEquals("'5'", DirectJdbcColumnDetails.mysqlDefaultSql(false, "5", ""));
        assertEquals("'it''s \\\\ x'", DirectJdbcColumnDetails.mysqlDefaultSql(false, "it's \\ x", ""));
        assertEquals("'NULL'", DirectJdbcColumnDetails.mysqlDefaultSql(false, "NULL", ""));
    }

    @Test
    public void mysqlExpressionDefaultsAreUnescapedAndWrapped() {
        assertEquals("(_utf8mb4'hola')",
                DirectJdbcColumnDetails.mysqlDefaultSql(false, "_utf8mb4\\'hola\\'", "DEFAULT_GENERATED"));
        assertEquals("(concat(_utf8mb4'x\\'y',_utf8mb4'b\\\\c'))",
                DirectJdbcColumnDetails.mysqlDefaultSql(false,
                        "concat(_utf8mb4\\'x\\\\\\'y\\',_utf8mb4\\'b\\\\\\\\c\\')", "DEFAULT_GENERATED"));
        assertEquals("(uuid())", DirectJdbcColumnDetails.mysqlDefaultSql(false, "uuid()", "DEFAULT_GENERATED"));
        assertEquals("CURRENT_TIMESTAMP(3)", DirectJdbcColumnDetails.mysqlDefaultSql(false,
                "CURRENT_TIMESTAMP(3)", "DEFAULT_GENERATED on update CURRENT_TIMESTAMP(3)"));
    }

    @Test
    public void mariaDbDefaultsAreAlreadySql() {
        assertEquals("'it''s \\\\ x'", DirectJdbcColumnDetails.mysqlDefaultSql(true, "'it''s \\\\ x'", ""));
        assertEquals("NULL", DirectJdbcColumnDetails.mysqlDefaultSql(true, "NULL", ""));
        assertEquals("current_timestamp(3)", DirectJdbcColumnDetails.mysqlDefaultSql(true, "current_timestamp(3)", ""));
        assertNull(DirectJdbcColumnDetails.mysqlDefaultSql(true, null, ""));
    }

    @Test
    public void onUpdateAndReferentialRules() {
        assertEquals("CURRENT_TIMESTAMP(3)",
                DirectJdbcColumnDetails.onUpdate("DEFAULT_GENERATED on update CURRENT_TIMESTAMP(3)"));
        assertEquals("current_timestamp()", DirectJdbcColumnDetails.onUpdate("on update current_timestamp()"));
        assertEquals("", DirectJdbcColumnDetails.onUpdate("auto_increment"));
        assertEquals("", DirectJdbcColumnDetails.onUpdate(null));
        assertEquals("CASCADE", DirectJdbcColumnDetails.referentialRule(DatabaseMetaData.importedKeyCascade));
        assertEquals("SET NULL", DirectJdbcColumnDetails.referentialRule(DatabaseMetaData.importedKeySetNull));
        assertEquals("NO ACTION", DirectJdbcColumnDetails.referentialRule(DatabaseMetaData.importedKeyNoAction));
    }
}
