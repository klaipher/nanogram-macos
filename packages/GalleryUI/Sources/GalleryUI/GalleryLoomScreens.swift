import InputDataUI

public enum GalleryLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("gallery.save", bundle: .module, makeLibraries: { _, arguments in
            let caption = arguments.native("caption", as: SaveNoticeCaption.self)
            return SaveModalLoomLibrary.make(caption: caption)
        })
    }
}
