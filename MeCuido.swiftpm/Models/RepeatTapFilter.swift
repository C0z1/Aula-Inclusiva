import Foundation

/// Ignora los toques que llegan demasiado seguidos después de uno aceptado.
/// Evita que un doble toque o un temblor cuente como dos acciones; no castiga ni avisa de nada.
struct RepeatTapFilter {
    static let defaultInterval: TimeInterval = 1

    let interval: TimeInterval
    private var lastAccepted: Date?

    init(interval: TimeInterval = RepeatTapFilter.defaultInterval) {
        self.interval = interval
    }

    mutating func accepts(at now: Date = .now) -> Bool {
        if let lastAccepted {
            let elapsed = now.timeIntervalSince(lastAccepted)
            // Si el reloj del iPad retrocedió, no se bloquea el botón.
            if elapsed >= 0, elapsed < interval { return false }
        }
        lastAccepted = now
        return true
    }
}
