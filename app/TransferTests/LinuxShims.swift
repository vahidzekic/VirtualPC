// The app code uses String(localized:) (String Catalog). swift-corelibs Foundation on Linux
// doesn't have it, so the Linux test build gets a pass-through version: the text stays as written.
#if !canImport(Darwin)
import Foundation

extension String {
    init(localized value: String) { self = value }
}
#endif
