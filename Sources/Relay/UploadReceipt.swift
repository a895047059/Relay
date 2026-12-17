import Foundation

/// Sample the bytes actually received on the host. SSH can buffer an entire
/// screenshot locally, so the sender's file offset isn't a delivery receipt.
struct UploadReceipt {
    typealias Observer = @Sendable (Int) -> Void
    let total:Int64
    let report:Observer
    private var pending=Data()
    private var last=0

    init(total:Int64,report:@escaping Observer) {
        self.total=total
        self.report=report
    }

    // The foreground cat keeps the SSH input stream. The observer only opens
    // the output file for a byte count and never reads from the SSH channel.
    static let receive = #"""
    : > "$target"
    owner_pid=$$
    (
      while kill -0 "$owner_pid" && [ -f "$target" ]; do
        count=$(wc -c < "$target") || break
        printf '\nR_BYTES\t%s\n' "$count"
        sleep 0.15 || break
      done
    ) </dev/null 2>/dev/null &
    meter_pid=$!
    rc=0
    cat > "$target" || rc=$?
    kill "$meter_pid" 2>/dev/null || :
    wait "$meter_pid" 2>/dev/null || :
    [ "$rc" -eq 0 ] || exit "$rc"
    """#

    mutating func consume(_ bytes:Data) {
        guard total>0 else {return}
        pending.append(bytes)
        while let end=pending.firstIndex(of:10) {
            let line=String(decoding:pending[..<end],as:UTF8.self)
            pending.removeSubrange(...end)
            guard line.hasPrefix("R_BYTES\t"),
                  let amount=Int64(line.dropFirst(8).trimmingCharacters(in:.whitespaces)),
                  amount>0,amount<=total else {continue}
            // Reserve 100% for a successful exit and a validated destination.
            let value=min(99,Int(100 * Double(amount) / Double(total)))
            if value>last {last=value;report(value)}
        }
        if pending.count>1024 {pending.removeAll(keepingCapacity:true)}
    }
}
