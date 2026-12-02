import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:supabase_flutter/supabase_flutter.dart';

class AppException implements Exception {
  AppException(this.message, {this.code, this.transcript});
  final String message;

  /// Lo que se alcanzó a oír, si la transcripción funcionó pero la interpretación falló.
  final String? transcript;

  /// Código corto y SEGURO para soporte (nunca contiene secretos).
  final String? code;
  @override
  String toString() => message;
}

/// Solo el rechazo transaccional de stock (SQLSTATE 22023 y mensaje propio)
/// garantiza que la venta NO fue confirmada. Errores de red NO permiten borrar
/// la solicitud idempotente porque el servidor pudo haber cobrado.
bool isConfirmedStockRejection(Object error) =>
    error is PostgrestException &&
    error.code == '22023' &&
    error.message.startsWith('Stock insuficiente para ');

/// v3.10: lo que ve el CLIENTE cuando a su cuenta le falta una actualización del servidor. Nunca nombres de archivos
/// SQL ni de Supabase: eso no lo entiende un bodeguero. En modo desarrollo se agrega la pista técnica para el programador.
String setupMissing([String? devDetail]) {
  const user = 'Esta función todavía no está activa en tu cuenta. Escríbenos por WhatsApp y la activamos.';
  return kDebugMode && devDetail != null ? '$user [Desarrollo: $devDetail]' : user;
}

/// Mensaje para el cliente con una pista técnica que solo se ve en modo desarrollo.
String forUser(String message, [String? devDetail]) => kDebugMode && devDetail != null ? '$message [Desarrollo: $devDetail]' : message;

/// Mensaje para el usuario. Explica la causa probable y deja un código corto para soporte;
/// nunca incluye claves, tokens ni respuestas completas del servidor.
String friendly(Object e) {
  if (e is AppException) return e.code == null ? e.message : '${e.message} (${e.code})';
  if (e is PostgrestException) {
    if (isConfirmedStockRejection(e)) {
      return 'Stock insuficiente. Revisa existencias y cantidades del carrito o registra una compra antes de cobrar.';
    }
    final c = e.code ?? '';
    if (c == '42P01' || c == 'PGRST205' || c == 'PGRST200') {
      return setupMissing('faltan tablas: ejecuta las migraciones SQL en Supabase ($c)');
    }
    if (c == '42703' || c == 'PGRST204') {
      return setupMissing('faltan columnas: ejecuta las migraciones SQL en Supabase ($c)');
    }
    if (c == '23505') return 'Ya existe un elemento con ese nombre. ($c)';
    if (c == '23514') return 'Hay un dato fuera de rango (por ejemplo, un precio negativo). ($c)';
    if (c == '42501') return 'Sin permiso para esta operación. Vuelve a iniciar sesión. ($c)';
    if (c == 'PGRST301' || c == 'PGRST303') return 'Sesión caducada. Vuelve a entrar. ($c)';
    return 'La base de datos respondió con un error. (${c.isEmpty ? 'db' : c})';
  }
  if (e is AuthException) return 'Sesión no válida. Vuelve a entrar.';
  final t = e.runtimeType.toString();
  if (t.contains('Socket') || t.contains('Client') || t.contains('Timeout') || t.contains('Handshake')) {
    return 'Sin conexión con el servidor. Revisa tu internet e inténtalo de nuevo.';
  }
  return 'Ocurrió un error inesperado. ($t)';
}
