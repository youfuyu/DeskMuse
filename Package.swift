// swift-tools-version: 5.9
import PackageDescription

let package = Package(name:"DeskMuse",platforms:[.macOS(.v14)],products:[
    .library(name:"DeskMuseTasks",targets:["DeskMuseTasks"]),
    .executable(name:"DeskMuseHook",targets:["DeskMuseHook"]),
    .executable(name:"DeskMuse",targets:["DeskMuse"])
],targets:[
    .target(name:"DeskMuseTasks",path:"TaskSystem"),
    .target(name:"HookBridge",path:"HookBridge"),
    .executableTarget(name:"DeskMuseHook",dependencies:["HookBridge"],path:"HookHelper"),
    .executableTarget(name:"DeskMuse",dependencies:["DeskMuseTasks","HookBridge"],path:"Sources"),
    .testTarget(name:"DeskMuseTests",dependencies:["DeskMuse","DeskMuseTasks","HookBridge"],path:"Tests",exclude:["Fixtures"])
])
