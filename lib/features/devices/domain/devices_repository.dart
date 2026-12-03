import '../../../core/errors/result.dart';
import 'device.dart';
import 'lights_settings.dart';
import 'thresholds.dart';

abstract interface class DevicesRepository {
  Future<Result<List<Device>>> list();

  /// Cambios en vivo de los módulos de la cuenta (Realtime).
  Stream<List<Device>> watch();

  /// Vincula un módulo con su código (RF-06); aplica los valores de fábrica (RF-07).
  Future<Result<Device>> claim({required String code, String? name});

  Future<Result<Device>> setLights(LightsChange change);

  Future<Result<Device>> setThresholds({
    required String deviceId,
    required Thresholds thresholds,
  });

  /// Hace sonar el buzzer de la cuna [milliseconds] ms. El puente lo recoge
  /// en su siguiente consulta (~3 s).
  Future<Result<void>> buzz({
    required String deviceId,
    required int milliseconds,
  });

  /// Inicia la alimentación (RF-25): el servo inclina el biberón [angle]
  /// grados durante [seconds] s. El puente lo recoge en su siguiente consulta.
  Future<Result<void>> feed({
    required String deviceId,
    required int angle,
    required int seconds,
  });

  /// Inicia un juego del juguete de [seconds] s (RF-28). El puente lo recoge
  /// en su siguiente consulta y manda `TOY` al Arduino.
  Future<Result<void>> playToy({
    required String deviceId,
    required int seconds,
  });

  /// Detiene el juego en curso del juguete.
  Future<Result<void>> stopToy({required String deviceId});

  /// Pide una foto de la habitación (RF-32). El puente la toma con la cámara de
  /// la PC en su siguiente consulta y la sube; aparece en la galería.
  Future<Result<void>> snapshot({required String deviceId});

  /// Pone la balanza del colchón en cero (comando `tare`, RF-11).
  Future<Result<void>> tare({required String deviceId});

  /// Vuelve a la configuración de fábrica del tipo de módulo (RF-07).
  Future<Result<Device>> resetConfig({required String deviceId});

  /// Desvincula el módulo de la cuenta y revoca su token (RF-06). El
  /// historial se conserva.
  Future<Result<void>> unclaim({required String deviceId});
}
