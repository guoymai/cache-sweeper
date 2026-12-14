import AppKit
import CoreGraphics
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

let colorSpace = CGColorSpaceCreateDeviceRGB()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

let bgTop      = rgb(42, 49, 60)     // 深蓝灰（上）
let bgBottom   = rgb(20, 24, 31)     // 近黑（下）
let handle     = rgb(242, 153, 74)   // 暖橙木柄
let handleDark = rgb(198, 106, 44)   // 握把深橙
let bristle    = rgb(255, 206, 94)   // 金黄刷毛
let bristleHi  = rgb(255, 231, 165)  // 刷毛高光
let metal      = rgb(156, 168, 186)  // 金属箍
let spark      = rgb(255, 255, 255, 0.82)

func render(_ size: Int) -> Data? {
    guard let context = CGContext(data: nil, width: size, height: size,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)

    // 背景渐变
    if let grad = CGGradient(colorsSpace: colorSpace,
                             colors: [bgTop, bgBottom] as CFArray,
                             locations: [0, 1]) {
        context.drawLinearGradient(grad, start: CGPoint(x: 0, y: 1024),
                                   end: CGPoint(x: 0, y: 0), options: [])
    }
    // 底部柔和光晕，增加层次
    context.setFillColor(rgb(255, 255, 255, 0.05))
    context.fillEllipse(in: CGRect(x: 60, y: 80, width: 760, height: 420))

    context.translateBy(x: 512, y: 512)
    context.saveGState()
    context.rotate(by: -0.62)   // 手柄朝右上、刷头朝左下，像正在清扫

    // 木柄
    context.setFillColor(handle)
    let handlePath = CGPath(roundedRect: CGRect(x: -26, y: -52, width: 52, height: 362),
                            cornerWidth: 26, cornerHeight: 26, transform: nil)
    context.addPath(handlePath)
    context.fillPath()

    // 握把头
    context.setFillColor(handleDark)
    let capPath = CGPath(roundedRect: CGRect(x: -36, y: 248, width: 72, height: 76),
                         cornerWidth: 32, cornerHeight: 32, transform: nil)
    context.addPath(capPath)
    context.fillPath()

    // 挂孔
    context.setFillColor(bgBottom)
    context.fillEllipse(in: CGRect(x: -11, y: 290, width: 22, height: 22))

    // 木柄高光
    context.setFillColor(rgb(255, 255, 255, 0.16))
    context.fill(CGRect(x: -15, y: -30, width: 8, height: 270))

    // 金属箍
    context.setFillColor(metal)
    let bandPath = CGPath(roundedRect: CGRect(x: -58, y: -106, width: 116, height: 58),
                          cornerWidth: 14, cornerHeight: 14, transform: nil)
    context.addPath(bandPath)
    context.fillPath()
    context.setFillColor(rgb(255, 255, 255, 0.3))
    context.fill(CGRect(x: -46, y: -76, width: 92, height: 9))

    // 刷毛：梯形 + 锯齿底边（一束束毛须）
    let bp = CGMutablePath()
    bp.move(to: CGPoint(x: -50, y: -100))
    bp.addLine(to: CGPoint(x: 50, y: -100))
    bp.addLine(to: CGPoint(x: 132, y: -292))
    let edges: [CGFloat] = [132, 79, 26, -26, -79, -132]
    var prev = edges[0]
    for i in 1..<edges.count {
        let mid = (prev + edges[i]) / 2
        bp.addLine(to: CGPoint(x: mid, y: -330))
        bp.addLine(to: CGPoint(x: edges[i], y: -292))
        prev = edges[i]
    }
    bp.closeSubpath()
    context.setFillColor(bristle)
    context.addPath(bp)
    context.fillPath()

    // 刷毛束高光线
    context.setStrokeColor(bristleHi)
    context.setLineWidth(8)
    context.setLineCap(.round)
    for f in [-0.6, -0.2, 0.2, 0.6] as [CGFloat] {
        context.beginPath()
        context.move(to: CGPoint(x: f * 44, y: -116))
        context.addLine(to: CGPoint(x: f * 116, y: -286))
        context.strokePath()
    }

    // 被扫起的灰尘：短动感线 + 小颗粒
    context.setStrokeColor(spark)
    context.setLineWidth(11)
    context.setLineCap(.round)
    let strokes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (-180, -318, -34, 26), (-96, -356, -28, 22), (-8, -320, -24, 18),
    ]
    for (x, y, dx, dy) in strokes {
        context.beginPath()
        context.move(to: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x + dx, y: y + dy))
        context.strokePath()
    }
    context.setFillColor(spark)
    context.fillEllipse(in: CGRect(x: -224, y: -282, width: 15, height: 15))
    context.fillEllipse(in: CGRect(x: -150, y: -398, width: 12, height: 12))
    context.fillEllipse(in: CGRect(x: -40, y: -372, width: 10, height: 10))

    context.restoreGState()

    guard let image = context.makeImage() else { return nil }
    let bitmap = NSBitmapImageRep(cgImage: image)
    return bitmap.representation(using: .png, properties: [:])
}

for (name, size) in entries {
    guard let data = render(size) else {
        FileHandle.standardError.write("Failed to render \(name)\n".data(using: .utf8)!)
        exit(1)
    }
    try data.write(to: output.appendingPathComponent(name))
}

print("iconset ready: \(output.path)")
