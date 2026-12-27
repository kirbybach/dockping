struct Settings: Codable, Equatable {
  var enabled = false
  var left = false
  var quiet = false
  var hideTitles = false
  var accessibility = false
  var sidebar = false
  var controls = false
  var questions = false
  var bounce = true
  var shortcut = false
  var usage = false

  // Optional backing values keep settings from older releases decodable.
  private var gapPoints: Int?
  private var widthPoints: Int?
  var dockGap: Int {
    get { min(108, max(3, gapPoints ?? 8)) }
    set { gapPoints = min(108, max(3, newValue)) }
  }
  var widgetWidth: Int {
    get { min(432, max(166, widthPoints ?? 324)) }
    set { widthPoints = min(432, max(166, newValue)) }
  }
}
