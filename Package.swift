// swift-tools-version: 5.9
import PackageDescription

let package = Package(name:"DeskMuse",platforms:[.macOS(.v14)],products:[
    .library(name:"DeskMuseTasks",targets:["DeskMuseTasks"]),
    .executable(name:"DeskMuseCodex",targets:["DeskMuseCodex"]),
    .executable(name:"DeskMuse",targets:["DeskMuse"])
],targets:[
    .target(name:"DeskMuseTasks",path:"TaskSystem"),
    .target(name:"CodexBridge",path:"CodexBridge"),
    .executableTarget(name:"DeskMuseCodex",dependencies:["CodexBridge"],path:"CodexHelper"),
    .executableTarget(name:"DeskMuse",dependencies:["DeskMuseTasks","CodexBridge"],path:"Sources"),
    .testTarget(name:"DeskMuseTests",dependencies:["DeskMuse","DeskMuseTasks","CodexBridge"],path:"Tests",exclude:["Fixtures"])
])
