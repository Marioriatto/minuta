/// Juguete (RF-27, RF-28): 3 botones con luz. La duración del juego se elige
/// al iniciarlo y no se guarda en el módulo.
abstract final class ToyRules {
  /// Duraciones ofrecidas en la app (minutos).
  static const durationsMinutes = [1, 2, 5, 10];
  static const defaultMinutes = 2;

  static bool isValidMinutes(int minutes) => durationsMinutes.contains(minutes);

  static int secondsFor(int minutes) => minutes * 60;
}

/// Estado del juguete tal como lo informa el puente en `reported_state`
/// (`playing`, `last_hits`, `last_misses`).
class ToyStatus {
  const ToyStatus({this.playing = false, this.lastHits, this.lastMisses});

  factory ToyStatus.fromReportedState(Map<String, Object?> state) {
    int? count(Object? raw) => raw is num && raw >= 0 ? raw.toInt() : null;
    final hits = count(state['last_hits']);
    final misses = count(state['last_misses']);
    return ToyStatus(
      playing: state['playing'] == true,
      // El resultado solo vale completo: con un dato faltante no se muestra.
      lastHits: misses == null ? null : hits,
      lastMisses: hits == null ? null : misses,
    );
  }

  /// Lo informa el puente; si el módulo está sin conexión puede ser viejo.
  final bool playing;
  final int? lastHits;
  final int? lastMisses;

  bool get hasResult => lastHits != null && lastMisses != null;
}
