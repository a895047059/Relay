import Foundation
import Security

/// Scoped to one interactive launch. Nothing in a remote screen or a password
/// prompt is interpreted as an unlock request without this launch's nonce.
struct MacUnlock {
    let prefix="RelayUnlock-"+UUID().uuidString+"-"
    private(set) var responded=false
    static func seal(_ data:Data,publicKey:String) -> String? {
        guard publicKey.utf8.count==88,let bytes=Data(base64Encoded:publicKey),
              bytes.count==65,bytes.first==4 else {return nil}
        let attrs=[kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,kSecAttrKeyClass:kSecAttrKeyClassPublic] as CFDictionary
        guard let key=SecKeyCreateWithData(bytes as CFData,attrs,nil),
              let packet=SecKeyCreateEncryptedData(key,.eciesEncryptionCofactorVariableIVX963SHA256AESGCM,data as CFData,nil)
        else {return nil}
        return (packet as Data).base64EncodedString()
    }
    mutating func challenge(_ value:String)->String? {
        guard !responded,value.hasPrefix(prefix+"key-") else {return nil}
        responded=true
        return String(value.dropFirst(prefix.count+4))
    }
    func command(_ next:String?,user:String) -> String {
        let run=next ?? #"exec "$SHELL" -l"#
        // No fallback to typing in a shell. A missing helper leaves the terminal usable.
        return """
        if [ "$(/usr/bin/uname -s)" = Darwin ] && [ "$(/usr/bin/id -un)" = \(SSH.quote(user)) ] && /usr/bin/xcode-select -p >/dev/null 2>&1; then
          RELAY_UNLOCK_PREFIX=\(SSH.quote(prefix)) /usr/bin/python3 -I -S -c \(SSH.quote(Self.helper)) 2>/dev/null || printf '\\033]0;\(prefix)failed\\007'
        else
          printf '\\033]0;\(prefix)unavailable\\007'
        fi
        \(run)
        """
    }

    // Use the system Security framework in this SSH login session. The remote
    // process creates a one-use EC key in memory. Only ciphertext crosses the
    // PTY, even on interruption or accidental terminal echo.
    static let helper = #"""
    import base64, ctypes as c, os, sys, termios, tty, select, time
    s=c.CDLL('/System/Library/Frameworks/Security.framework/Security')
    f=c.CDLL('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
    P=c.c_void_p
    def call(lib,name,ret,*args):
        fn=getattr(lib,name)
        fn.restype=ret
        fn.argtypes=list(args[::2])
        return fn(*args[1::2])
    def const(name):
        return P.in_dll(s,'kSec'+name)
    def data(ref):
        if not ref: raise ValueError()
        return c.string_at(call(f,'CFDataGetBytePtr',P,P,ref),call(f,'CFDataGetLength',c.c_long,P,ref))
    prefix=os.environ.pop('RELAY_UNLOCK_PREFIX','')
    if not prefix: raise ValueError()
    def status(msg):
        os.write(1,('\033]0;'+prefix+msg+'\007').encode())
    chain=P()
    if s.SecKeychainOpen(os.path.expanduser('~/Library/Keychains/login.keychain-db').encode(),c.byref(chain)):
        raise ValueError()
    def unlocked():
        flags=c.c_uint32()
        if s.SecKeychainGetStatus(chain,c.byref(flags)): raise ValueError()
        return flags.value & 1
    if unlocked():
        status('open')
        sys.exit(0)
    n=c.c_int(256)
    size=call(f,'CFNumberCreate',P,P,None,c.c_int,9,P,c.byref(n))
    keys=(P*2)(const('AttrKeyType'),const('AttrKeySizeInBits'))
    vals=(P*2)(const('AttrKeyTypeECSECPrimeRandom'),size)
    opts=call(f,'CFDictionaryCreate',P,P,None,P,keys,P,vals,c.c_long,2,P,None,P,None)
    key=call(s,'SecKeyCreateRandomKey',P,P,opts,P,None)
    if not key: raise ValueError()
    pub=call(s,'SecKeyCopyPublicKey',P,P,key)
    raw=data(call(s,'SecKeyCopyExternalRepresentation',P,P,pub,P,None))
    old=termios.tcgetattr(0)
    try:
        tty.setraw(0)
        status('key-'+base64.b64encode(raw).decode())
        buf=bytearray()
        deadline=time.monotonic()+20
        while len(buf)<8192:
            if not select.select([0],[],[],max(0,deadline-time.monotonic()))[0]: raise TimeoutError()
            b=os.read(0,1)
            if not b: raise EOFError()
            if b==b'\n': break
            buf.extend(b)
        else: raise ValueError()
    finally:
        termios.tcsetattr(0,termios.TCSAFLUSH,old)
    packet=base64.b64decode(buf,validate=True)
    if not packet: raise ValueError()
    blob=call(f,'CFDataCreate',P,P,None,c.c_char_p,packet,c.c_long,len(packet))
    alg=const('KeyAlgorithmECIESEncryptionCofactorVariableIVX963SHA256AESGCM')
    pw=data(call(s,'SecKeyCreateDecryptedData',P,P,key,P,alg,P,blob,P,None))
    # The login keychain and auxiliary stores can have different outcomes.
    # Report only the observed state of the login keychain, never the password's validity.
    s.SecKeychainUnlock(chain,len(pw),pw,1)
    if not unlocked(): raise ValueError()
    status('open')
    """#
}
