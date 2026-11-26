import '../../../core/errors/result.dart';

/// Foto de la habitación (RF-32) tomada por la cámara de la PC del puente.
/// [imageUrl] es una URL firmada y temporal (el bucket es privado).
class Capture {
  const Capture({
    required this.id,
    required this.createdAt,
    required this.sizeBytes,
    required this.imageUrl,
  });

  final String id;
  final DateTime createdAt;
  final int sizeBytes;
  final String imageUrl;
}

/// Fotos más recientes de un módulo de habitación, de la más nueva a la más vieja.
abstract interface class CapturesRepository {
  Future<Result<List<Capture>>> recent(String deviceId, {int limit = 30});
}
