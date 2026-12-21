import Foundation
import Security
import Darwin

extension CredentialRequest {
    func send()->Data? {
        // Standalone command-line fixtures have no app bundle. A packaged
        // client never falls back to a different keychain identity on failure.
        guard Bundle.main.bundleURL.pathExtension=="app" else {return perform()}
        let url=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RelayKeychain")
        var code:SecStaticCode?
        guard let rule=Self.requirement(Self.helperID),
              SecStaticCodeCreateWithPath(url as CFURL,[],&code)==errSecSuccess,let code,
              SecStaticCodeCheckValidity(code,[],rule)==errSecSuccess,
              let payload=try? JSONEncoder().encode(self),payload.count<=65536 else {return nil}
        let job=Process(),input=Pipe(),output=Pipe()
        job.executableURL=url
        job.environment=[:]
        job.standardInput=input;job.standardOutput=output;job.standardError=FileHandle.nullDevice
        do {
            _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
            try job.run()
            try input.fileHandleForWriting.write(contentsOf:payload)
            try input.fileHandleForWriting.close()
            let data=output.fileHandleForReading.readDataToEndOfFile()
            job.waitUntilExit()
            return job.terminationStatus==0 ? data:nil
        } catch {
            try? input.fileHandleForWriting.close()
            return nil
        }
    }
}
