import Foundation

final class StorageQueue {
    static let shared = StorageQueue()
    let queue = DispatchQueue(label: "com.sensehome.storage", qos: .utility)
    private var generations: [String: Int] = [:]

    private init() {}

    static func debounce(key: String, delay: TimeInterval, action: @escaping () -> Void) {
        shared.queue.async {
            let generation = (shared.generations[key] ?? 0) + 1
            shared.generations[key] = generation
            shared.queue.asyncAfter(deadline: .now() + delay) {
                guard shared.generations[key] == generation else { return }
                shared.generations.removeValue(forKey: key)
                action()
            }
        }
    }

    static func immediate(key: String, action: @escaping () -> Void) {
        shared.queue.async {
            shared.generations[key] = (shared.generations[key] ?? 0) + 1
            action()
        }
    }

    static func async(_ action: @escaping () -> Void) {
        shared.queue.async(execute: action)
    }

    static func barrier() {
        shared.queue.sync {}
    }
}
