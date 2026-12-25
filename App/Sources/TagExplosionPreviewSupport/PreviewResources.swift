import Foundation

/// GET, HEAD und Byte-Bereiche teilen die Dekodierung, aber weder
/// Antwort noch Lebensdauer der einzelnen HTTP-Verbindung.
@MainActor
final class PreviewResources {
    typealias Resource = PreviewPlaylist.Resource
    typealias Completion = (Result<Resource?, Error>) -> Void

    private final class Job {
        var clients: [ObjectIdentifier: Completion] = [:]
        var task: Task<Void, Never>?
    }

    private let load: @MainActor @Sendable (String) async throws -> Resource?
    private var jobs: [String: Job] = [:]
    private var cache: [(String, Resource)] = []

    init(load: @escaping @MainActor @Sendable (String) async throws -> Resource?) {
        self.load = load
    }

    func request(_ path: String, for client: ObjectIdentifier, completion: @escaping Completion) {
        if let index = cache.firstIndex(where: { $0.0 == path }) {
            let hit = cache.remove(at: index)
            cache.append(hit)
            completion(.success(hit.1))
            return
        }
        if let job = jobs[path] {
            job.clients[client] = completion
            return
        }
        let job = Job()
        jobs[path] = job
        job.clients[client] = completion
        job.task = Task { [weak self, weak job, load] in
            let result: Result<Resource?, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await load(path))
            } catch {
                result = .failure(error)
            }
            // Nach einem Abbruch kann derselbe Pfad schon wieder laden.
            guard let self, let job, jobs[path] === job else { return }
            jobs[path] = nil
            if case .success(let resource?) = result, !path.hasSuffix(".m3u8") {
                cache.append((path, resource))
                if cache.count > 5 { cache.removeFirst() }
            }
            for respond in job.clients.values { respond(result) }
        }
    }

    func cancel(_ client: ObjectIdentifier) {
        for (path, job) in jobs {
            guard job.clients.removeValue(forKey: client) != nil else { continue }
            if job.clients.isEmpty {
                jobs[path] = nil
                job.task?.cancel()
            }
            return
        }
    }

    func stop() {
        for job in jobs.values { job.task?.cancel() }
        jobs.removeAll()
        cache.removeAll()
    }
}
