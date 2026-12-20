import SwiftUI

/// Pli de l'iPhone Duo dans la vue (iOS 27.1, `ReservedRegion.division`),
/// nil ailleurs ou quand il ne traverse pas la vue. Apple demande de garder
/// les éléments interactifs et le texte hors de cette bande.
@MainActor
func foldFrame(in proxy: GeometryProxy) -> CGRect? {
    #if DUO_SDK
    if #available(iOS 27.1, *) {
        if let frame = proxy.reservedRegions(kind: .division).first?.frame,
           !frame.isNull, !frame.isEmpty {
            return frame
        }
    }
    #endif
    return nil
}
