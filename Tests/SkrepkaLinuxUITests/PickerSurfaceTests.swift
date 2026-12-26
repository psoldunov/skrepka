import Testing

@testable import SkrepkaLinuxUI

@Suite("Picker: which window it is")
struct PickerSurfaceTests {
    @Test("layer-shell wins, X11 gets a plain window, other Wayland a maximized one")
    func chosen() {
        #expect(PickerSurface.chosen(hasLayerShell: true, isX11: false) == .layerShell)
        #expect(PickerSurface.chosen(hasLayerShell: false, isX11: true) == .plain)
        #expect(PickerSurface.chosen(hasLayerShell: false, isX11: false) == .maximized)
    }
}
