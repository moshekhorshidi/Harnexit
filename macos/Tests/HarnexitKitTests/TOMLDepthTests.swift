import HarnexitKit
import Testing

@Test func tomlBoundsNestedContainers() throws {
  for (opening, closing) in [("[", "]"), ("{x=", "}"), ("[{x=", "}]")] {
    func validate(_ count: Int) throws {
      let text =
        "x=" + String(repeating: opening, count: count) + "1"
        + String(repeating: closing, count: count)
      try ContextShare.validate(path: "config.toml", text: text)
    }
    let limit = opening == "[{x=" ? 32 : 64
    try validate(limit)
    #expect(throws: HubError.self) { try validate(limit + 1) }
    #expect(throws: HubError.self) { try validate(20_000) }
  }
}
