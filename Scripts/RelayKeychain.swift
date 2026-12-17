import Foundation
import Security
import Darwin

@main enum RelayKeychain {
    private static func permitted(_ parent:pid_t)->Bool {
        guard parent>1,parent==getppid(),
              let requirement=CredentialRequest.requirement(CredentialRequest.appID) else {return false}
        var code:SecCode?
        let query=[kSecGuestAttributePid as String:NSNumber(value:parent)]
        guard SecCodeCopyGuestWithAttributes(nil,query as CFDictionary,[],&code)==errSecSuccess,let code,
              SecCodeCheckValidity(code,[],requirement)==errSecSuccess else {return false}
        var url:CFURL?
        var disk:SecStaticCode?
        guard SecCodeCopyStaticCode(code,[],&disk)==errSecSuccess,let disk,
              SecCodeCopyPath(disk,[],&url)==errSecSuccess,let url else {return false}
        let contents=(url as URL).appendingPathComponent("Contents")
        let expected=contents.appendingPathComponent("Helpers/RelayKeychain")
        guard let own=Bundle.main.executableURL else {return false}
        return expected.resolvingSymlinksInPath().path==own.resolvingSymlinksInPath().path && getppid()==parent
    }
    static func main() {
        let parent=getppid()
        var input=stat(),output=stat()
        guard CommandLine.arguments.count==1,fstat(0,&input)==0,input.st_mode & S_IFMT==S_IFIFO,
              fstat(1,&output)==0,output.st_mode & S_IFMT==S_IFIFO,permitted(parent) else {exit(1)}
        let bytes=FileHandle.standardInput.readDataToEndOfFile()
        guard bytes.count<=65536,let request=try? JSONDecoder().decode(CredentialRequest.self,from:bytes),
              getppid()==parent,let result=request.perform(),getppid()==parent else {exit(1)}
        FileHandle.standardOutput.write(result)
    }
}
