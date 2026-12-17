// swift-tools-version:6.2
import PackageDescription
let package = Package(name:"Relay", platforms:[.macOS(.v14)],
    dependencies:[.package(path:".build/SwiftTerm")],
    targets:[
        .binaryTarget(name:"Sparkle",path:".build/Sparkle/Sparkle.xcframework"),
        .executableTarget(name:"Relay",dependencies:["SwiftTerm","Sparkle"],
            swiftSettings:[.swiftLanguageMode(.v5)],
            linkerSettings:[.unsafeFlags(["-Xlinker","-rpath","-Xlinker","@executable_path/../Frameworks"])]),
        .testTarget(name:"RelayTests",dependencies:["Relay"],swiftSettings:[.swiftLanguageMode(.v5)])
    ])
