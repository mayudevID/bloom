#!/usr/bin/swift

import CoreImage
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sourceURL = root.appendingPathComponent("assets/icons/logo_launcher.png")
let androidRoot = root.appendingPathComponent("android/app/src/dev/res")
let iosCatalog = root.appendingPathComponent("ios/Runner/Assets.xcassets")
let productionAppIcon = iosCatalog.appendingPathComponent("AppIcon.appiconset")
let developmentAppIcon = iosCatalog.appendingPathComponent("AppIconDev.appiconset")
let fileManager = FileManager.default
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CIContext(options: [.useSoftwareRenderer: true])

guard let source = CIImage(contentsOf: sourceURL) else {
  fatalError("Cannot read launcher icon at \(sourceURL.path)")
}

let grayscaleFilter = CIFilter(name: "CIColorControls")!
grayscaleFilter.setValue(source, forKey: kCIInputImageKey)
grayscaleFilter.setValue(0.0, forKey: kCIInputSaturationKey)
guard let grayscale = grayscaleFilter.outputImage else {
  fatalError("Could not create the grayscale launcher icon")
}

func writeIcon(size: Int, to destination: URL) throws {
  let scaleFilter = CIFilter(name: "CILanczosScaleTransform")!
  scaleFilter.setValue(grayscale, forKey: kCIInputImageKey)
  scaleFilter.setValue(
    NSNumber(value: Double(size) / grayscale.extent.width),
    forKey: kCIInputScaleKey
  )
  scaleFilter.setValue(1.0, forKey: kCIInputAspectRatioKey)
  guard let scaled = scaleFilter.outputImage?.cropped(
    to: CGRect(x: 0, y: 0, width: size, height: size)
  ) else {
    throw NSError(
      domain: "BloomIconGeneration",
      code: 1,
      userInfo: [NSLocalizedDescriptionKey: "Could not scale icon to \(size)x\(size)"]
    )
  }

  try fileManager.createDirectory(
    at: destination.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try context.writePNGRepresentation(
    of: scaled,
    to: destination,
    format: .RGBA8,
    colorSpace: colorSpace,
    options: [:]
  )
}

for (density, size) in [
  ("mdpi", 48),
  ("hdpi", 72),
  ("xhdpi", 96),
  ("xxhdpi", 144),
  ("xxxhdpi", 192),
] {
  let directory = androidRoot.appendingPathComponent("mipmap-\(density)")
  for name in ["launcher_icon.png", "ic_launcher.png"] {
    try writeIcon(size: size, to: directory.appendingPathComponent(name))
  }
}

let contentsURL = productionAppIcon.appendingPathComponent("Contents.json")
let contentsData = try Data(contentsOf: contentsURL)
guard
  let contents = try JSONSerialization.jsonObject(with: contentsData) as? [String: Any],
  let images = contents["images"] as? [[String: Any]]
else {
  fatalError("Could not parse \(contentsURL.path)")
}

if fileManager.fileExists(atPath: developmentAppIcon.path) {
  try fileManager.removeItem(at: developmentAppIcon)
}
try fileManager.createDirectory(
  at: developmentAppIcon,
  withIntermediateDirectories: true
)
try contentsData.write(to: developmentAppIcon.appendingPathComponent("Contents.json"))

for image in images {
  guard let filename = image["filename"] as? String else {
    continue
  }
  let pattern = #"Icon-App-([0-9.]+)x[0-9.]+@([0-9.]+)x\.png"#
  guard let match = filename.range(of: pattern, options: .regularExpression) else {
    fatalError("Unrecognized AppIcon filename: \(filename)")
  }
  let dimensions = String(filename[match])
  let numbers = dimensions
    .replacingOccurrences(of: "Icon-App-", with: "")
    .replacingOccurrences(of: ".png", with: "")
    .split(whereSeparator: { $0 == "x" || $0 == "@" })
  guard numbers.count == 3,
    let points = Double(numbers[0]),
    let scale = Double(numbers[2])
  else {
    fatalError("Could not determine pixel size for \(filename)")
  }
  let pixels = Int((points * scale).rounded())
  try writeIcon(
    size: pixels,
    to: developmentAppIcon.appendingPathComponent(filename)
  )
}

print("Generated grayscale development icons from \(sourceURL.path).")
