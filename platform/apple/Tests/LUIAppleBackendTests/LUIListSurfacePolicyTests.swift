import Testing
@testable import LUIAppleBackend

@Test("Apple plain lists keep rows transparent")
func plainListRowsAreTransparent() {
    #expect(LUIListSurfacePolicy.usesTransparentBackground(listStyle: "plain"))
    #expect(!LUIListSurfacePolicy.usesTransparentBackground(listStyle: "inset"))
    #expect(!LUIListSurfacePolicy.usesTransparentBackground(listStyle: "inset-grouped"))
}
