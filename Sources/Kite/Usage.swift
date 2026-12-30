import Foundation
import SQLite3

struct Count {
    var input = 0, cached = 0, output = 0
    var total: Int { input + output }
}

extension Count {
    init?(_ row: Gateway.JSON) {
        typealias JSON = Gateway.JSON
        if let u = row["usageMetadata"] as? JSON, let prompt = u["promptTokenCount"] as? Int {
            input = prompt
            cached = u["cachedContentTokenCount"] as? Int ?? 0
            output = ((u["candidatesTokenCount"] ?? u["responseTokenCount"]) as? Int ?? 0) + (u["thoughtsTokenCount"] as? Int ?? 0)
            return
        }
        let source = row["response"] as? JSON ?? row["message"] as? JSON ?? row
        guard let u = source["usage"] as? JSON else { return nil }
        if let prompt = u["prompt_tokens"] as? Int {
            input = prompt
            cached = u["prompt_cache_hit_tokens"] as? Int ?? (u["prompt_tokens_details"] as? JSON)?["cached_tokens"] as? Int ?? 0
            output = u["completion_tokens"] as? Int ?? 0
        } else {
            guard u["input_tokens"] is Int || u["output_tokens"] is Int else { return nil }
            let read = u["cache_read_input_tokens"] as? Int ?? 0
            input = (u["input_tokens"] as? Int ?? 0) + read + (u["cache_creation_input_tokens"] as? Int ?? 0)
            cached = (u["input_tokens_details"] as? JSON)?["cached_tokens"] as? Int ?? read
            output = u["output_tokens"] as? Int ?? 0
        }
    }
}

actor Usage {
    static let book = Usage()
    private var ratios = [String:Double]()
    private lazy var db: OpaquePointer? = {
        guard !previewing else { return nil }
        let folder = URL.applicationSupportDirectory.appending(path: "Kite")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let schema = """
            PRAGMA journal_mode=WAL;
            PRAGMA synchronous=NORMAL;
            CREATE TABLE IF NOT EXISTS use(hour INTEGER, model TEXT, session TEXT, input INTEGER, cached INTEGER,
                output INTEGER, calls INTEGER, guessed INTEGER, PRIMARY KEY(hour, model, session)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS session(id TEXT PRIMARY KEY, time INTEGER, title TEXT);
            """
        guard sqlite3_open(folder.appending(path: "usage.sqlite").path, &handle) == SQLITE_OK,
              sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { sqlite3_close(handle); return nil }
        return handle
    }()

    private func run(_ sql: String, _ values: [Any] = [], row: (OpaquePointer) -> Void = { _ in }) {
        var statement: OpaquePointer?
        guard let db, sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        for (i,value) in values.enumerated() {
            let index = Int32(i + 1)
            if let n = value as? Int { sqlite3_bind_int64(statement, index, Int64(n)) }
            else { sqlite3_bind_text(statement, index, value as! String, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        }
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    func name(_ id: UUID, _ title: String) {
        let line = title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if !line.isEmpty { run("INSERT OR REPLACE INTO session VALUES(?,?,?)", [id.uuidString, Int(Date.now.timeIntervalSince1970), String(line.prefix(80))]) }
    }
    func forgetNames() { run("DELETE FROM session") }

    func add(_ report: Count?, model: String, session: UUID? = nil, sent: Int = 0, pictures: Int = 0, received: Int = 0) {
        let images = pictures * 1000, rate = ratios[model] ?? 0.25
        if let report, sent > 0, report.input > images { ratios[model] = Double(report.input - images) / Double(sent) }
        var count = report ?? Count(input: Int(Double(sent) * rate) + images)
        let guessed = report == nil || count.output == 0 && received > 0
        if guessed { count.output = Int(Double(received) * rate) }
        run("""
            INSERT INTO use VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(hour,model,session) DO UPDATE SET
            input=input+excluded.input, cached=cached+excluded.cached, output=output+excluded.output,
            calls=calls+excluded.calls, guessed=guessed+excluded.guessed
            """, [Int(Date.now.timeIntervalSince1970) / 3600, model, session?.uuidString ?? "",
                  count.input, count.cached, count.output, 1, guessed ? 1 : 0])
    }

    struct Item: Identifiable {
        let id: String, title: String, time: Date
        var tokens: Int
    }
    struct Summary {
        var count = Count(), hours = [Date:Int](), models = [String:Int](), sessions = [Item]()
    }
    func summary(since start: Date) -> Summary {
        var result = Summary()
        let hour = Int(start.timeIntervalSince1970 / 3600)
        run("SELECT hour,sum(input),sum(cached),sum(output) FROM use WHERE hour>=? GROUP BY hour", [hour]) { s in
            let input = Int(sqlite3_column_int64(s, 1)), output = Int(sqlite3_column_int64(s, 3))
            result.count.input += input; result.count.cached += Int(sqlite3_column_int64(s, 2)); result.count.output += output
            result.hours[Date(timeIntervalSince1970: sqlite3_column_double(s, 0) * 3600)] = input + output
        }
        run("SELECT model,sum(input+output) FROM use WHERE hour>=? GROUP BY model", [hour]) { s in
            result.models[String(cString: sqlite3_column_text(s, 0))] = Int(sqlite3_column_int64(s, 1))
        }
        run("""
            SELECT coalesce(id,''),coalesce(title,''),time,sum(input+output) FROM use LEFT JOIN session ON session.id=use.session
            WHERE hour>=? GROUP BY id ORDER BY id IS NULL DESC,time DESC LIMIT ?
            """, [hour,100]) { s in
            result.sessions.append(Item(id: String(cString: sqlite3_column_text(s, 0)), title: String(cString: sqlite3_column_text(s, 1)),
                                        time: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)), tokens: Int(sqlite3_column_int64(s, 3))))
        }
        return result
    }
}
