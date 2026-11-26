/// Alimentación simplificada (RF-25): un servo inclina el biberón [angle]
/// grados durante [seconds] segundos y vuelve solo a reposo.
class FeederSettings {
  const FeederSettings({
    this.angle = FeederRules.defaultAngle,
    this.seconds = FeederRules.defaultSeconds,
  });

  /// Lee `devices.config` (valores de fábrica de `device_kinds`). Si falta un
  /// valor o está fuera de rango se usa el de fábrica.
  factory FeederSettings.fromConfig(Map<String, Object?> config) {
    int pick(Object? raw, int fallback, bool Function(int) valid) {
      final v = raw is num ? raw.toInt() : null;
      return (v != null && valid(v)) ? v : fallback;
    }

    return FeederSettings(
      angle: pick(
        config['angle'],
        FeederRules.defaultAngle,
        FeederRules.isValidAngle,
      ),
      seconds: pick(
        config['seconds'],
        FeederRules.defaultSeconds,
        FeederRules.isValidSeconds,
      ),
    );
  }

  final int angle;
  final int seconds;
}

/// Límites compartidos con el firmware (`SERVO,<0-180>,<1-30>`).
abstract final class FeederRules {
  static const minAngle = 10;
  static const maxAngle = 180;
  static const minSeconds = 1;
  static const maxSeconds = 30;
  static const defaultAngle = 90;
  static const defaultSeconds = 5;

  static bool isValidAngle(int v) => v >= minAngle && v <= maxAngle;
  static bool isValidSeconds(int v) => v >= minSeconds && v <= maxSeconds;

  /// Lo que tarda el puente en recoger el comando (consulta cada 3 s).
  static const pickupDelay = Duration(seconds: 3);

  /// Tiempo que la app muestra "Alimentando…" tras enviar el comando (CM-99).
  /// Es una estimación: la app no espera la confirmación del puente.
  static Duration inProgressFor(FeederSettings settings) =>
      pickupDelay + Duration(seconds: settings.seconds);
}
