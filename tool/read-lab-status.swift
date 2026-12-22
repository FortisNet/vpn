// Offline fallback when a live Flutter chart prevents UiAutomator from going idle.
// Read only the disposable lab screenshot and return one boolean exit status.
import Foundation
import Vision

guard CommandLine.arguments.count == 2 else { exit(2) }
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.usesLanguageCorrection = false
let image = URL(fileURLWithPath: CommandLine.arguments[1])
try VNImageRequestHandler(url: image, options: [:]).perform([request])
let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
guard lines.contains(where: { $0.contains("AEGIS-128L") && $0.contains("Lab") }),
      lines.contains(where: { $0.contains("App-only test") }) else { exit(1) }
