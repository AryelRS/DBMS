/* Adaptado para DBMS Flutter el 24-09-2026 a partir de Mobile DB Manager.
 * Cambios: puente Flutter, mensajes en español y ajustes de seguridad/compatibilidad.
 * Procedencia y licencia Apache-2.0: véanse NOTICE y LICENSE en la raíz.
 */
/*
 * Copyright 2008-present MongoDB, Inc.
 * Licensed under the Apache License, Version 2.0.
 *
 * Adaptación Android: no existe JMX y el registro es una operación vacía.
 */

package com.mongodb.management;

/**
 * Sustitución Android de la implementación JMX del controlador MongoDB.
 */
@SuppressWarnings("deprecation")
public final class JMXMBeanServer implements MBeanServer {
    public JMXMBeanServer() {}

    @Override
    public void registerMBean(Object mBean, String mBeanName) {
        // Android no incluye JMX; las estadísticas permanecen dentro del proceso.
    }

    @Override
    public void unregisterMBean(String mBeanName) {
        // Android no incluye JMX y no requiere cancelar registros.
    }
}
