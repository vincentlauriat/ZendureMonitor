import SwiftUI

/// Pli de l'iPhone Duo dans la vue (iOS 27.1, `ReservedRegion.division`),
/// nil ailleurs ou quand il ne traverse pas la vue. Apple demande de garder
/// les éléments interactifs et le texte hors de cette bande.
/// Seule une charnière verticale qui traverse la vue sert au partage en deux
/// panneaux ; une bande horizontale (autre orientation) est ignorée.
func foldFrame(in proxy: GeometryProxy) -> CGRect? {
    #if DUO_SDK
    if #available(iOS 27.1, *) {
        if let frame = proxy.reservedRegions(kind: .division).first?.frame,
           !frame.isNull, !frame.isEmpty, frame.height > frame.width,
           frame.midX > 0, frame.midX < proxy.size.width {
            return frame
        }
    }
    #endif
    return nil
}
