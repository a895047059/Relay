import AppKit

// Relay 03 • Stacked glass terminals. Work in a 1024 pt, bottom-left canvas.
// Each representation is drawn at its final pixel scale, including the prompt.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func isolated(_ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

func glass(_ path: NSBezierPath, _ colors: [NSColor], _ angle: CGFloat) {
    NSGradient(colors: colors)!.draw(in: path, angle: angle)
}

func rim(_ path: NSBezierPath, width: CGFloat, strength: CGFloat) {
    isolated {
        path.addClip()
        let c = NSGraphicsContext.current!.cgContext
        c.addPath(path.cgPath)
        c.setLineWidth(width * 2)
        c.replacePathWithStrokedPath()
        c.clip()
        glass(path, [color(0xffffff,0.18),color(0xffffff,0.04),color(0xffffff,strength)], 72)
    }
}

func paint(pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    let small = pixels <= 32
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: scale, y: scale)
    func shade(_ path: NSBezierPath, _ tint: NSColor, _ dy: CGFloat, _ radius: CGFloat) {
        isolated {
            cg.setShadow(offset: CGSize(width: 0, height: -dy * scale),
                         blur: radius * scale, color: tint.cgColor)
            tint.setFill()
            path.fill()
        }
    }

    let base = NSBezierPath(roundedRect: CGRect(x:98,y:98,width:828,height:828),
                            xRadius:203, yRadius:203)
    shade(base, color(0x172042,0.44), 23, 32)
    shade(base, color(0x1b2147,0.45), 7, 9)
    glass(base, [color(0xd2d6ea),color(0xedeff8),color(0xffffff)], 83)
    isolated {
        base.addClip()
        glass(base, [color(0xffffff,0.35),color(0xffffff,0),color(0xb4bddc,0.28)], -28)
        let foot = NSGradient(colors: [color(0x6a739b,0.26),color(0x939bb9,0)])!
        foot.draw(from: CGPoint(x:512,y:98), to: CGPoint(x:512,y:126), options:[])
    }
    rim(base,width:6,strength:0.92)

    let back = NSBezierPath(roundedRect:CGRect(x:174,y:340,width:580,height:429),xRadius:63,yRadius:63)
    shade(back,color(0x4254bd,0.39),15,32)
    glass(back,[color(0xa9d1ff),color(0x699bff),color(0x5371ed)],-17)
    glass(back,[color(0xb3baff,0.06),color(0x4251e4,0.17),color(0xd6ecff,0.46)],90)
    rim(back,width:6,strength:0.92)

    let pane = NSBezierPath(roundedRect:CGRect(x:264,y:254,width:584,height:431),xRadius:64,yRadius:64)
    shade(pane,color(0x5232dc,0.53),29,58)
    shade(pane,color(0x3826ca,0.44),9,17)
    glass(pane,[color(0x534efb),color(0x4231e6),color(0x7239ff)],9)
    isolated {
        pane.addClip()
        // The overlap appears denser behind the foreground glass.
        glass(back,[color(0x382ade,0.1),color(0x291cc4,0.25)],-14)
        let glow = NSGradient(colors:[color(0xbda5ff,0.54),color(0x9473ff,0.18),color(0x997eff,0)])!
        glow.draw(from:CGPoint(x:512,y:254),to:CGPoint(x:512,y:410),options:[])
        glass(pane,[color(0xf6f6ff,0.18),color(0xbcabff,0),color(0xebe2ff,0.10)],-50)
    }
    rim(pane,width:6,strength:0.83)

    // A wider, pixel-aligned cursor and bolder chevron survive menu and list sizes.
    let prompt = NSBezierPath()
    if small {
        prompt.move(to:CGPoint(x:352,y:576))
        prompt.line(to:CGPoint(x:480,y:480))
        prompt.line(to:CGPoint(x:352,y:384))
    } else {
        prompt.move(to:CGPoint(x:369,y:548))
        prompt.line(to:CGPoint(x:473,y:478))
        prompt.line(to:CGPoint(x:369,y:408))
    }
    prompt.lineWidth = small ? 65 : pixels <= 64 ? 40 : 30
    prompt.lineJoinStyle = .round
    prompt.lineCapStyle = .square
    let cursor = small ? CGRect(x:512,y:352,width:192,height:64)
                       : CGRect(x:522,y:396,width:120,height:pixels <= 64 ? 40 : 30)
    isolated {
        cg.setShadow(offset:.zero,blur:12*scale,color:color(0xffffff,0.34).cgColor)
        NSColor.white.set()
        prompt.stroke()
        NSBezierPath(roundedRect:cursor,xRadius:4,yRadius:4).fill()
    }
}

for size in [16,32,128,256,512] {
    for density in [1,2] {
        let n = size * density
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,
                                     samplesPerPixel:4,hasAlpha:true,isPlanar:false,
                                     colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        isolated {
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)!
            paint(pixels:n)
        }
        let name = "icon_\(size)x\(size)" + (density == 2 ? "@2x":"") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name))
    }
}
