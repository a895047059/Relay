import AppKit
import ImageIO

final class DraftFiles:NSScrollView {
    private let strip=NSView()
    private(set) var paths=[String]()
    var didChange:(()->Void)?
    override init(frame:NSRect) {
        super.init(frame:frame)
        drawsBackground=false
        documentView=strip
        isHidden=true
    }
    required init?(coder:NSCoder) {fatalError()}
    func clear() {
        paths.removeAll()
        strip.subviews.forEach{$0.removeFromSuperview()}
        strip.frame = .zero
        didChange?()
    }
    @objc private func removeChip(_ button:NSButton) {
        guard let i=strip.subviews.firstIndex(of:button) else {return}
        paths.remove(at:i)
        button.removeFromSuperview()
        arrange()
    }
    private func arrange() {
        var x:CGFloat=0
        for button in strip.subviews {
            button.frame.origin=CGPoint(x:x,y:0)
            x+=button.frame.width+6
        }
        strip.frame=CGRect(x:0,y:0,width:x,height:30)
        didChange?()
    }
    func add(_ uploaded:[String],payload:PastePayload,local:Bool=false) {
        var thumbnails=[(NSButton,URL?,Data?)]()
        for (i,path) in uploaded.enumerated() {
            let name:String
            if local,case let .files(urls)=payload,urls.indices.contains(i) {name=urls[i].lastPathComponent}
            else if local {name=tr("Screenshot.png")}
            else {name=(path as NSString).lastPathComponent}
            let button=NSButton(title:" "+String(name.prefix(21))+"  ×",target:self,action:#selector(removeChip))
            button.font = .systemFont(ofSize:12)
            button.bezelStyle = .accessoryBarAction
            button.imagePosition = .imageLeading
            button.image=NSImage(systemSymbolName:"doc",accessibilityDescription:nil)
            button.imageScaling = .scaleProportionallyDown
            button.toolTip=tr("Remove from draft · ")+name+tr(" (keep original)")
            button.setAccessibilityLabel(tr("Remove attachment · ")+name)
            button.sizeToFit()
            button.frame.size=CGSize(width:min(218,button.frame.width+22),height:30)
            paths.append(path)
            strip.addSubview(button)
            guard paths.count<=8 else {continue}
            switch payload {
            case .image(let data,_):thumbnails.append((button,nil,data))
            case .files(let urls):
                if urls.indices.contains(i),["png","jpeg","jpg","heic","webp","gif","tiff"].contains(urls[i].pathExtension.lowercased()) {
                    thumbnails.append((button,urls[i],nil))
                }
            }
        }
        arrange()
        strip.subviews.last?.scrollToVisible(strip.subviews.last?.bounds ?? .zero)
        Task {
            for (button,url,data) in thumbnails where button.superview != nil {
                let thumbnail=await Task.detached(priority:.utility) { () -> CGImage? in
                    let image=data.flatMap{CGImageSourceCreateWithData($0 as CFData,nil)} ??
                        url.flatMap{CGImageSourceCreateWithURL($0 as CFURL,nil)}
                    guard let image else {return nil}
                    return CGImageSourceCreateThumbnailAtIndex(image,0,[
                        kCGImageSourceThumbnailMaxPixelSize:48,kCGImageSourceCreateThumbnailFromImageAlways:true,
                        kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true] as CFDictionary)
                }.value
                if let thumbnail {
                    button.image=NSImage(cgImage:thumbnail,size:NSSize(width:23,height:23))
                }
            }
        }
    }
}
