import Testing
@testable import LUIAppleBackend

@Test("Apple plain lists keep rows transparent")
func plainListRowsAreTransparent() {
    #expect(LUIListSurfacePolicy.usesTransparentBackground(listStyle: "plain"))
    #expect(!LUIListSurfacePolicy.usesTransparentBackground(listStyle: "inset"))
    #expect(!LUIListSurfacePolicy.usesTransparentBackground(listStyle: "inset-grouped"))
}


@Test("Apple plain lists hide the native scroll background")
func plainListScrollBackgroundIsHidden() {
    #expect(LUIListSurfacePolicy.scrollContentBackgroundVisibility(listStyle: "plain", background: nil) == .hidden)
    #expect(LUIListSurfacePolicy.scrollContentBackgroundVisibility(listStyle: "inset", background: nil) == .visible)
    #expect(LUIListSurfacePolicy.scrollContentBackgroundVisibility(listStyle: "inset", background: .clear) == .hidden)
}
