import Foundation
import Darwin

final class Transport {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let serial = DispatchQueue(label:"app.harbor.write",qos:.userInitiated)
    private let reader = DispatchQueue(label:"app.harbor.read",qos:.userInitiated)
    private let backlog = DispatchSemaphore(value:128)
    private var stopped = false
    var onMessage: ((Message) -> Void)?
    var onEnd: (() -> Void)?

    func start(_ payload: Message) throws {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable:"harbor-engine") else {
            throw "找不到内置连接组件，请重新构建 Harbor.app。".localizedFailure
        }
        process.executableURL = executable
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let file = output.fileHandleForReading
        let gate = backlog
        reader.async { [weak self] in
            var buffer = Data()
            var chunk = [UInt8](repeating:0,count:65536)
            while true {
                let count = chunk.withUnsafeMutableBytes {Darwin.read(file.fileDescriptor,$0.baseAddress,$0.count)}
                if count < 0 && errno == EINTR {continue}
                guard count > 0 else {break}
                var tail = chunk.prefix(count)
                while let end = tail.firstIndex(of:10) {
                    buffer.append(contentsOf:tail[..<end])
                    if let v = try? JSONSerialization.jsonObject(with:buffer) as? Message {
                        gate.wait()
                        DispatchQueue.main.async { [weak self] in
                            defer { gate.signal() }
                            guard let self, !self.stopped else { return }
                            self.onMessage?(v)
                        }
                    }
                    buffer.removeAll(keepingCapacity:buffer.count < 524288)
                    tail = tail[tail.index(after:end)...]
                }
                buffer.append(contentsOf:tail)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.stopped else {return}
                self.onEnd?()
            }
        }
        send(["op":"connect","profile":payload])
    }
    func send(_ value: Message) {
        guard !stopped else {return}
        let file = input.fileHandleForWriting
        serial.async {
            guard var d = try? JSONSerialization.data(withJSONObject:value,options:[.withoutEscapingSlashes]) else { return }
            d.append(10)
            try? file.write(contentsOf:d)
        }
    }
    func stop() {
        if stopped {return}
        stopped = true
        let file = input.fileHandleForWriting
        serial.async { try? file.close() }
        let proc = process
        DispatchQueue.global().asyncAfter(deadline:.now()+5.0) {
            if proc.isRunning { proc.terminate() }
        }
    }
    deinit { stop() }
}

extension Dictionary where Key == String,Value == Any {
    func str(_ key:String) -> String { self[key] as? String ?? "" }
    func num(_ key:String) -> Int64 { (self[key] as? NSNumber)?.int64Value ?? 0 }
    func flag(_ key:String) -> Bool { self[key] as? Bool ?? false }
}
