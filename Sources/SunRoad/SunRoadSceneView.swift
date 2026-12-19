import SceneKit
import SwiftUI
import ZendureCore

/// Ce que la scène SunRoad affiche — piloté par les checkboxes du HUD.
struct SunRoadVisibility: Equatable {
    var buildings = true
    var roads = true
    var arc = true
    var panels = true
    var compass = true
    var energy = true
    /// Courbes de la journée posées au sol — la frise les montre déjà, à plat.
    var curves = false
}

/// Flux d'énergie quantifiés en « nombre de billes » (0–4) — la cadence des
/// billes montre l'intensité sans reconstruire la scène à chaque watt.
struct SunRoadFlows: Equatable {
    var solar = 0
    var grid = 0
    var batteryCharge = 0
    var batteryDischarge = 0

    /// 0 W → rien ; puis 4 paliers (≤150, ≤500, ≤1200, au-delà).
    static func bucket(_ watts: Double) -> Int {
        switch watts {
        case ..<20: 0
        case ..<150: 1
        case ..<500: 2
        case ..<1200: 3
        default: 4
        }
    }

    init(solar: Int = 0, grid: Int = 0, batteryCharge: Int = 0, batteryDischarge: Int = 0) {
        self.solar = solar
        self.grid = grid
        self.batteryCharge = batteryCharge
        self.batteryDischarge = batteryDischarge
    }

    init(moment: SunMoment) {
        self.init(
            solar: Self.bucket(moment.solar ?? 0),
            grid: Self.bucket(moment.grid ?? 0),
            batteryCharge: Self.bucket(max(-(moment.battery ?? 0), 0)),
            batteryDischarge: Self.bucket(max(moment.battery ?? 0, 0))
        )
    }
}

/// Ce que le prochain clic dans la scène désigne.
enum SunRoadPicking: Equatable {
    case none
    /// Un bâtiment devient la maison, centre exact de la scène.
    case house
    /// L'endroit cliqué (toit ou sol) devient celui du champ de panneaux.
    case panels(UUID)
}

/// La scène 3D « SunRoad » : le quartier, la maison, les panneaux, la course
/// du soleil et sa lumière (ombres portées réelles). Vue du nord vers le sud :
/// le soleil passe derrière la maison, de l'est à gauche vers l'ouest à
/// droite, dans le même sens que la frise.
struct SunRoadSceneView: NSViewRepresentable {
    var latitude: Double
    var longitude: Double
    var date: Date
    var arrays: [PanelArray]
    /// Le quartier (Overpass/OSM : bâtiments + routes) — vide tant que non
    /// chargé : la maison placeholder assure l'intérim.
    var neighborhood: SunRoadNeighborhood
    var visibility: SunRoadVisibility
    /// Flux du moment affiché (billes animées).
    var flows: SunRoadFlows = SunRoadFlows()
    /// Courbes 5 min du jour affiché (nil = tranche non mesurée), pour le
    /// calque « Courbes au sol ».
    var dayCurves: DayGroundCurves?
    /// Production et consommation du moment affiché ; nil = inconnues.
    var solarWatts: Double?
    var homeWatts: Double?
    /// Calage et ombrage appliqués à la production attendue.
    var correction: SolarCorrection = .none
    /// Couverture nuageuse 0…1 — assombrit lumière et ciel.
    var cloudCover: Double = 0
    var picking: SunRoadPicking = .none
    var onPickBuilding: ((Int) -> Void)? = nil
    /// Point cliqué, en mètres (est, nord, hauteur) depuis la maison.
    var onPickPlace: ((UUID, Double, Double, Double) -> Void)? = nil

    struct DayGroundCurves: Equatable {
        var day: String
        var solar: [Double?]
        var home: [Double?]
    }

    private static let domeRadius = 96.0
    /// Tailles (en unités de scène) des textes 3D : lettres cardinales et
    /// badge de consommation — des géométries, pas des styles de texte.
    private static let cardinalTextSize: CGFloat = 6
    private static let badgeTextSize: CGFloat = 3.2

    /// Teintes des rôles énergétiques (palette commune), figées pour SceneKit.
    private static let solarColor = EnergyPalette.sceneColor(EnergyPalette.solarName)
    private static let homeColor = EnergyPalette.sceneColor(EnergyPalette.homeName)
    private static let batteryColor = EnergyPalette.sceneColor(EnergyPalette.batteryName)
    private static let gridColor = EnergyPalette.sceneColor(EnergyPalette.gridName)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = PickableSCNView()
        view.installClickRecognizer()
        let scene = SCNScene()
        view.scene = scene
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false

        // Caméra orbitale native (glisser pour tourner, molette pour zoomer),
        // au nord de la maison. Elle recule quand le soleil monte haut, pour
        // garder la maison ET sa course dans le cadre, hiver comme été.
        let highest = SunCalc.compute(at: date, latitude: latitude, longitude: longitude).maxElevation
        let season = min(max((highest - 25) / 45, 0), 1)
        let target = SCNVector3(0, 12 + 14 * season, 0)
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = target

        let camera = SCNCamera()
        camera.zNear = 4
        camera.zFar = 900
        camera.fieldOfView = 52
        // Occlusion ambiante : assoit les volumes au sol.
        camera.screenSpaceAmbientOcclusionIntensity = 1.1
        camera.screenSpaceAmbientOcclusionRadius = 5
        // Sans ce biais, les murs lointains se strient.
        camera.screenSpaceAmbientOcclusionBias = 0.5
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(-10 - 14 * season, 40 + 14 * season, -88 - 44 * season)
        cameraNode.look(at: target)
        scene.rootNode.addChildNode(cameraNode)
        view.framedCamera = camera

        buildStaticNodes(in: scene, coordinator: context.coordinator)
        context.coordinator.view = view
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        if let pickable = view as? PickableSCNView {
            pickable.picking = picking
            pickable.onPickBuilding = onPickBuilding
            pickable.onPickPlace = onPickPlace
        }

        // L'arc du jour ne dépend que du jour et du lieu — reconstruit
        // uniquement quand l'un des deux change.
        let scheme = context.environment.colorScheme
        if coordinator.scheme != scheme {
            coordinator.scheme = scheme
            coordinator.neighborhoodKey = .empty
            coordinator.originKey = ""
            coordinator.groundMaterial?.diffuse.contents = SunRoadPalette(scheme).ground
            coordinator.cardinalMaterial?.diffuse.contents = SunRoadPalette(scheme).cardinal
            coordinator.badgeKey = .min
        }
        let dayKey = "\(Calendar.current.startOfDay(for: date).timeIntervalSince1970)-\(latitude)-\(longitude)"
        if coordinator.arcKey != dayKey {
            coordinator.arcKey = dayKey
            rebuildSunArc(coordinator: coordinator)
        }
        if coordinator.arraysKey != arrays {
            coordinator.arraysKey = arrays
            coordinator.panelsKey = ""
            // La courbe de production prévue dépend de l'orientation des
            // champs : la refaire quand un slider bouge.
            coordinator.ribbonKey = ""
        }
        // Reconstruire aussi quand l'ORIGINE change (maison désignée au
        // clic) : les données OSM restent valables, seule la projection
        // bouge — sans ça, le quartier restait projeté sur l'ancien centre.
        let originKey = "\(latitude),\(longitude)"
        if coordinator.neighborhoodKey != neighborhood || coordinator.originKey != originKey {
            coordinator.neighborhoodKey = neighborhood
            coordinator.originKey = originKey
            rebuildBuildings(coordinator: coordinator)
            rebuildRoads(coordinator: coordinator)
            coordinator.panelsKey = ""
            coordinator.flowsKey = nil
            coordinator.badgeKey = .min
        }
        // Les panneaux luisent avec la production (par dixièmes du pic).
        let peak = arrays.reduce(0) { $0 + $1.peakWatts }
        let glow = peak > 0 ? Int((min((solarWatts ?? 0) / peak * 2, 1) * 10).rounded()) : 0
        if coordinator.panelsKey != "\(glow)" {
            coordinator.panelsKey = "\(glow)"
            rebuildPanels(coordinator: coordinator, glow: Double(glow) / 10)
            coordinator.flowsKey = nil
        }
        // Réduire les animations : billes immobiles. Le réglage fait partie
        // de la clé, sinon basculer l'option ne reconstruirait pas les billes.
        let reduceMotion = context.environment.accessibilityReduceMotion
        if coordinator.flowsKey != flows || coordinator.reduceMotionKey != reduceMotion {
            coordinator.flowsKey = flows
            coordinator.reduceMotionKey = reduceMotion
            rebuildFlows(coordinator: coordinator, animated: !reduceMotion)
        }
        let showsCurves = visibility.energy && visibility.curves
        let ribbonKey = "\(dayKey)-\(dayCurves?.day ?? "")-\(dayCurves?.solar.compactMap { $0 }.count ?? 0)"
        if showsCurves, coordinator.ribbonKey != ribbonKey || coordinator.ribbonCorrection != correction {
            coordinator.ribbonKey = ribbonKey
            coordinator.ribbonCorrection = correction
            rebuildRibbon(coordinator: coordinator)
        }
        // Le badge ne se reconstruit que par pas de 10 W — pas de rebuild de
        // texte à chaque relevé.
        let badgeKey = homeWatts.map { Int($0 / 10) } ?? -1
        if coordinator.badgeKey != badgeKey {
            coordinator.badgeKey = badgeKey
            rebuildBadge(coordinator: coordinator)
        }
        // Visibilité par couche (checkboxes du HUD). La maison placeholder
        // ne vaut que sans données OSM ; le soleil-lumière reste toujours là.
        coordinator.buildingsNode?.isHidden = !visibility.buildings
        coordinator.placeholderHouse?.isHidden = !visibility.buildings || !neighborhood.buildings.isEmpty
        coordinator.roadsNode?.isHidden = !visibility.roads
        coordinator.arcNode?.isHidden = !visibility.arc
        coordinator.panelsNode?.isHidden = !visibility.panels
        coordinator.compassNode?.isHidden = !visibility.compass
        coordinator.flowsNode?.isHidden = !visibility.energy
        coordinator.energyPropsNode?.isHidden = !visibility.energy
        coordinator.ribbonNode?.isHidden = !showsCurves
        coordinator.consumptionNode?.isHidden = !showsCurves
        coordinator.badgeNode?.isHidden = !visibility.energy
        updateSun(coordinator: coordinator)
    }

    // MARK: - Décor fixe

    private func buildStaticNodes(in scene: SCNScene, coordinator: Coordinator) {
        let root = scene.rootNode
        coordinator.scene = scene

        // Sol : se perd dans la brume de l'horizon, sans bord visible.
        let ground = SCNCylinder(radius: 520, height: 0.4)
        ground.radialSegmentCount = 96
        ground.firstMaterial?.lightingModel = .lambert
        ground.firstMaterial?.diffuse.contents = SunRoadPalette(coordinator.scheme ?? .dark).ground
        coordinator.groundMaterial = ground.firstMaterial
        // Au-delà du soleil : la brume teinterait le carré de son halo.
        scene.fogStartDistance = 230
        scene.fogEndDistance = 400
        scene.fogDensityExponent = 1.4
        let groundNode = SCNNode(geometry: ground)
        groundNode.position = SCNVector3(0, -0.2, 0)
        groundNode.name = "ground"
        root.addChildNode(groundNode)

        // Anneau de boussole au bord de la voûte + lettres cardinales,
        // regroupés pour être masquables d'un bloc.
        let compass = SCNNode()
        root.addChildNode(compass)
        coordinator.compassNode = compass
        let ring = SCNTorus(ringRadius: Self.domeRadius, pipeRadius: 0.18)
        ring.firstMaterial?.diffuse.contents = NSColor.white.withAlphaComponent(0.35)
        let ringNode = SCNNode(geometry: ring)
        ringNode.position = SCNVector3(0, 0.1, 0)
        compass.addChildNode(ringNode)

        let cardinals: [(String, Double)] = [("N", 0), ("E", 90), ("S", 180), ("O", 270)]
        let cardinalMaterial = SCNMaterial()
        cardinalMaterial.lightingModel = .constant
        cardinalMaterial.diffuse.contents = SunRoadPalette(coordinator.scheme ?? .dark).cardinal
        coordinator.cardinalMaterial = cardinalMaterial
        for (letter, azimuth) in cardinals {
            let text = SCNText(string: letter, extrusionDepth: 0.3)
            text.font = NSFont.systemFont(ofSize: Self.cardinalTextSize, weight: .bold)
            text.materials = [cardinalMaterial]
            let node = SCNNode(geometry: text)
            let p = SunRoadGeometry.domePoint(azimuth: azimuth, elevation: 0, radius: Self.domeRadius + 5)
            // Centrer le glyphe sur son point d'ancrage.
            let (minB, maxB) = text.boundingBox
            node.pivot = SCNMatrix4MakeTranslation((minB.x + maxB.x) / 2, minB.y, 0)
            node.position = SCNVector3(p.x, 1, p.z)
            node.constraints = [SCNBillboardConstraint()]
            compass.addChildNode(node)
        }

        // La maison (placeholder Phase A — remplacée par le bâtiment OSM réel
        // en phase B) : murs + toit à deux pentes.
        let house = SCNNode()
        let walls = SCNBox(width: 9, height: 5, length: 7, chamferRadius: 0)
        walls.firstMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.92, alpha: 1)
        let wallsNode = SCNNode(geometry: walls)
        wallsNode.position = SCNVector3(0, 2.5, 0)
        house.addChildNode(wallsNode)
        let roof = SCNPyramid(width: 10, height: 2.6, length: 8)
        roof.firstMaterial?.diffuse.contents = NSColor(calibratedRed: 0.55, green: 0.28, blue: 0.22, alpha: 1)
        let roofNode = SCNNode(geometry: roof)
        roofNode.position = SCNVector3(0, 5, 0)
        house.addChildNode(roofNode)
        house.enumerateChildNodes { node, _ in node.castsShadow = true }
        root.addChildNode(house)
        coordinator.placeholderHouse = house

        // Lumière ambiante (relevée/abaissée selon l'heure dans updateSun).
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 300
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        root.addChildNode(ambientNode)
        coordinator.ambientLight = ambient

        // Le soleil : sphère émissive + lumière directionnelle qui la suit.
        let sunSphere = SCNSphere(radius: 3.5)
        sunSphere.firstMaterial?.lightingModel = .constant
        sunSphere.firstMaterial?.diffuse.contents = Self.solarColor.blended(withFraction: 0.35, of: .white)
        let halo = SCNPlane(width: 34, height: 34)
        halo.firstMaterial?.lightingModel = .constant
        halo.firstMaterial?.diffuse.contents = SunRoadPalette.halo(Self.solarColor)
        halo.firstMaterial?.writesToDepthBuffer = false
        let haloNode = SCNNode(geometry: halo)
        haloNode.constraints = [SCNBillboardConstraint()]
        haloNode.castsShadow = false
        let sunNode = SCNNode(geometry: sunSphere)
        sunNode.castsShadow = false
        sunNode.addChildNode(haloNode)
        root.addChildNode(sunNode)
        coordinator.sunNode = sunNode

        let sunLight = SCNLight()
        sunLight.type = .directional
        sunLight.castsShadow = true
        sunLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        sunLight.shadowSampleCount = 8
        sunLight.shadowRadius = 3
        sunLight.shadowColor = NSColor.black.withAlphaComponent(0.55)
        let lightNode = SCNNode()
        lightNode.light = sunLight
        lightNode.constraints = [SCNLookAtConstraint(target: house)]
        root.addChildNode(lightNode)
        coordinator.sunLight = sunLight
        coordinator.sunLightNode = lightNode

        // Conteneurs reconstruits à la volée.
        let arc = SCNNode()
        root.addChildNode(arc)
        coordinator.arcNode = arc
        let panels = SCNNode()
        root.addChildNode(panels)
        coordinator.panelsNode = panels
        let buildingsContainer = SCNNode()
        root.addChildNode(buildingsContainer)
        coordinator.buildingsNode = buildingsContainer
        let roadsContainer = SCNNode()
        root.addChildNode(roadsContainer)
        coordinator.roadsNode = roadsContainer

        // Ancres des flux d'énergie : pylône réseau au nord-est, bloc
        // batterie contre la maison. Masquables avec la couche Énergie.
        let props = SCNNode()
        root.addChildNode(props)
        coordinator.energyPropsNode = props

        let pylonMaterial = SCNMaterial()
        pylonMaterial.diffuse.contents = NSColor(calibratedWhite: 0.30, alpha: 1)
        let mast = SCNNode(geometry: SCNBox(width: 0.8, height: 9, length: 0.8, chamferRadius: 0))
        mast.geometry?.materials = [pylonMaterial]
        mast.position = SCNVector3(Self.pylonAnchor.x, 4.5, Self.pylonAnchor.z)
        mast.castsShadow = true
        props.addChildNode(mast)
        let crossarm = SCNNode(geometry: SCNBox(width: 4.5, height: 0.5, length: 0.5, chamferRadius: 0))
        crossarm.geometry?.materials = [pylonMaterial]
        crossarm.position = SCNVector3(Self.pylonAnchor.x, 7.8, Self.pylonAnchor.z)
        crossarm.castsShadow = true
        props.addChildNode(crossarm)

        let batteryGeometry = SCNBox(width: 2.6, height: 1.6, length: 1.6, chamferRadius: 0.15)
        batteryGeometry.firstMaterial?.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.35, blue: 0.35, alpha: 1)
        let battery = SCNNode(geometry: batteryGeometry)
        coordinator.batteryBox = battery
        battery.castsShadow = true
        props.addChildNode(battery)

        let flowsContainer = SCNNode()
        root.addChildNode(flowsContainer)
        coordinator.flowsNode = flowsContainer
        let ribbonContainer = SCNNode()
        root.addChildNode(ribbonContainer)
        coordinator.ribbonNode = ribbonContainer
        let consumptionContainer = SCNNode()
        root.addChildNode(consumptionContainer)
        coordinator.consumptionNode = consumptionContainer
        let badgeContainer = SCNNode()
        root.addChildNode(badgeContainer)
        coordinator.badgeNode = badgeContainer
    }

    // MARK: - Flux d'énergie (billes animées, à la Helios)

    private static let pylonAnchor = SCNVector3(28, 0, -22)
    /// Rayons des cercles horaires au sol : production (réel + prévu) côté
    /// arc, consommation en retrait — deux anneaux voisins qui ne se
    /// mélangent pas.
    private static let productionRadius = domeRadius - 8
    private static let consumptionRadius = domeRadius - 14
    /// Hauteur (m) du pic des courbes au sol — commune aux trois séries pour
    /// que l'œil compare des hauteurs comparables.
    private static let curveMaxHeight = 26.0

    private func rebuildFlows(coordinator: Coordinator, animated: Bool) {
        guard let container = coordinator.flowsNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }

        let house = coordinator.house
        let roof = SCNVector3(house.x, house.height + 0.8, house.z)
        // Batterie contre le mur ouest : à droite de la maison, vue du nord.
        let battery = SCNVector3(house.x - house.halfWidth - 2.2, 0, house.z)
        coordinator.batteryBox?.position = SCNVector3(battery.x, 0.8, battery.z)
        let wall = SCNVector3(house.x - house.halfWidth * 0.6, house.height * 0.5, house.z)

        // Panneaux → maison (production solaire). Panneaux sur le toit même :
        // le trajet s'élève pour rester visible.
        for panel in coordinator.panelAnchors.prefix(3) {
            let top = SCNVector3((panel.x + roof.x) / 2, max(panel.y, roof.y) + 5, (panel.z + roof.z) / 2)
            addBeads(to: container, count: flows.solar, color: Self.solarColor, animated: animated,
                     path: [SCNVector3(panel.x, panel.y + 0.6, panel.z), top, SCNVector3(roof.x - 2, roof.y, roof.z - 2)])
        }
        // Pylône → maison (soutirage réseau).
        addBeads(to: container, count: flows.grid, color: Self.gridColor, animated: animated,
                 path: [SCNVector3(Self.pylonAnchor.x, 7.5, Self.pylonAnchor.z),
                        SCNVector3((Self.pylonAnchor.x + roof.x) / 2, 9.5, (Self.pylonAnchor.z + roof.z) / 2), roof])
        // Maison ↔ batterie (charge / décharge) : même teinte, le sens est
        // donné par le trajet des billes, pas par la couleur.
        let box = SCNVector3(battery.x, 1.9, battery.z - 1)
        addBeads(to: container, count: flows.batteryCharge, color: Self.batteryColor, animated: animated,
                 path: [wall, SCNVector3((wall.x + box.x) / 2, house.height + 2, box.z), box])
        addBeads(to: container, count: flows.batteryDischarge, color: Self.batteryColor, animated: animated,
                 path: [box, SCNVector3((wall.x + box.x) / 2, house.height + 2, box.z), wall])
    }

    /// `count` billes émissives qui parcourent `path` en boucle, décalées
    /// dans le temps pour former un chapelet régulier — ou, sans animation,
    /// posées immobiles à intervalles réguliers le long du trajet.
    private func addBeads(to container: SCNNode, count: Int, color: NSColor, animated: Bool,
                          path: [SCNVector3]) {
        guard count > 0, path.count >= 2 else { return }
        // Durées proportionnelles aux longueurs de segment (vitesse constante).
        var lengths: [Double] = []
        for (a, b) in zip(path, path.dropFirst()) {
            lengths.append(Double(
                ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y) + (b.z - a.z) * (b.z - a.z))
            ).squareRoot())
        }
        let total = lengths.reduce(0, +)
        guard total > 0 else { return }
        let tripDuration = 2.4

        for index in 0..<count {
            let sphere = SCNSphere(radius: 0.5)
            sphere.firstMaterial?.diffuse.contents = color
            sphere.firstMaterial?.emission.contents = color
            let bead = SCNNode(geometry: sphere)
            bead.castsShadow = false
            guard animated else {
                bead.position = Self.point(along: path, lengths: lengths,
                                           at: total * (Double(index) + 0.5) / Double(count))
                container.addChildNode(bead)
                continue
            }
            bead.position = path[0]
            bead.opacity = 0

            var trip: [SCNAction] = [.fadeIn(duration: 0.1)]
            for (segment, length) in zip(path.dropFirst(), lengths) {
                trip.append(.move(to: segment, duration: tripDuration * length / total))
            }
            trip.append(.fadeOut(duration: 0.1))
            trip.append(.move(to: path[0], duration: 0))
            let loop = SCNAction.repeatForever(.sequence(trip))
            // Décalage initial pour répartir les billes le long du chemin.
            bead.runAction(.sequence([.wait(duration: tripDuration * Double(index) / Double(count)), loop]))
            container.addChildNode(bead)
        }
    }

    /// Point situé à `distance` du départ le long de la polyligne `path`.
    private static func point(along path: [SCNVector3], lengths: [Double], at distance: Double) -> SCNVector3 {
        var remaining = distance
        for (index, length) in lengths.enumerated() {
            if remaining <= length, length > 0 {
                let a = path[index], b = path[index + 1]
                let t = CGFloat(remaining / length)
                return SCNVector3(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
            }
            remaining -= length
        }
        return path[path.count - 1]
    }

    // MARK: - Ruban de production sur l'arc

    /// Production au sol, à la Helios : la RÉELLE en bâtons de teinte solaire (un
    /// par quart d'heure), la PRÉVUE (ciel clair, SolarGeometry sur les champs
    /// configurés — suit la timeline et les sliders d'orientation) en courbe
    /// de la même teinte, translucide. Même cercle, même base au sol, même échelle (le
    /// plus haut des deux pics) : les hauteurs se comparent directement —
    /// chaque bâton devrait toucher la courbe si la journée tient sa
    /// promesse.
    private func rebuildRibbon(coordinator: Coordinator) {
        guard let container = coordinator.ribbonNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        rebuildConsumptionCurve(coordinator: coordinator)

        let startOfDay = Calendar.current.startOfDay(for: date)
        var forecast: [(anchor: SunRoadGeometry.Point3, watts: Double)] = []
        for index in stride(from: 0, to: 288, by: 3) {  // pas de 15 min
            let instant = startOfDay.addingTimeInterval(Double(index) * 300)
            let sun = SunCalc.compute(at: instant, latitude: latitude, longitude: longitude)
            guard sun.elevation > 0 else { continue }
            let watts = SolarGeometry.clearSkyWatts(for: arrays, sunElevation: sun.elevation,
                                                    sunAzimuth: sun.azimuth, correction: correction)
            forecast.append((SunRoadGeometry.domePoint(azimuth: sun.azimuth, elevation: 0,
                                                       radius: Self.productionRadius), watts))
        }
        let forecastPeak = forecast.map(\.watts).max() ?? 0
        let measured = dayCurves?.solar ?? []
        let scale = max(measured.compactMap { $0 }.max() ?? 0, forecastPeak, 1)

        if forecastPeak > 1 {
            let expected = SCNMaterial()
            // Prévu : teinte solaire translucide (la prévision ailleurs dans
            // l'app est la même teinte atténuée, en pointillés).
            expected.diffuse.contents = Self.solarColor.withAlphaComponent(0.45)
            expected.emission.contents = (Self.solarColor.blended(withFraction: 0.6, of: .black) ?? Self.solarColor)
            let points = forecast.map {
                SunRoadGeometry.Point3(x: $0.anchor.x,
                                       y: 0.5 + Self.curveMaxHeight * $0.watts / scale,
                                       z: $0.anchor.z)
            }
            for (a, b) in zip(points, points.dropFirst()) {
                container.addChildNode(Self.segment(from: a, to: b, radius: 0.24, material: expected))
            }
        }

        guard !measured.isEmpty else { return }
        let material = SCNMaterial()
        // Réel : teinte solaire pleine.
        material.diffuse.contents = Self.solarColor
        material.emission.contents = (Self.solarColor.blended(withFraction: 0.6, of: .black) ?? Self.solarColor)

        for index in stride(from: 0, to: measured.count, by: 3) {  // pas de 15 min
            guard let watts = measured[index], watts > 1 else { continue }
            let instant = startOfDay.addingTimeInterval(Double(index) * 300)
            let sun = SunCalc.compute(at: instant, latitude: latitude, longitude: longitude)
            guard sun.elevation > 0 else { continue }
            let p = SunRoadGeometry.domePoint(azimuth: sun.azimuth, elevation: 0,
                                             radius: Self.productionRadius)
            let height = max(0.5 + Self.curveMaxHeight * watts / scale, 0.8)
            let bar = SCNCylinder(radius: 0.35, height: height)
            bar.materials = [material]
            let node = SCNNode(geometry: bar)
            node.position = SCNVector3(p.x, height / 2, p.z)
            node.castsShadow = false
            container.addChildNode(node)
        }
    }

    /// Consommation maison : courbe CONTINUE sur le cercle horaire complet, à
    /// la Helios — chaque tranche de 5 min est placée à l'azimut du soleil de
    /// cet instant (le cercle continue côté nord la nuit), près du sol,
    /// hauteur ∝ watts sur son propre pic. Piquets verticaux tous les quarts
    /// d'heure : la grille qui rend la hauteur lisible (les pointillés
    /// d'Helios).
    private func rebuildConsumptionCurve(coordinator: Coordinator) {
        guard let container = coordinator.consumptionNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        let homeCurve = dayCurves?.home ?? []
        let homePeak = homeCurve.compactMap { $0 }.max() ?? 0
        guard homePeak > 1 else { return }

        let lineMaterial = SCNMaterial()
        lineMaterial.diffuse.contents = Self.homeColor
        lineMaterial.emission.contents = (Self.homeColor.blended(withFraction: 0.5, of: .black) ?? Self.homeColor)
        let postMaterial = SCNMaterial()
        postMaterial.diffuse.contents = Self.homeColor.withAlphaComponent(0.35)

        let startOfDay = Calendar.current.startOfDay(for: date)
        let points: [SunRoadGeometry.Point3?] = homeCurve.enumerated().map { index, watts in
            guard let watts else { return nil }
            let instant = startOfDay.addingTimeInterval(Double(index) * 300)
            let sun = SunCalc.compute(at: instant, latitude: latitude, longitude: longitude)
            let ground = SunRoadGeometry.domePoint(azimuth: sun.azimuth, elevation: 0,
                                                   radius: Self.consumptionRadius)
            return SunRoadGeometry.Point3(x: ground.x,
                                          y: 0.5 + Self.curveMaxHeight * max(watts, 0) / homePeak,
                                          z: ground.z)
        }
        // Une tranche non mesurée coupe la courbe.
        for case let (a?, b?) in zip(points, points.dropFirst()) {
            container.addChildNode(Self.segment(from: a, to: b, radius: 0.28, material: lineMaterial))
        }
        for index in stride(from: 0, to: points.count, by: 3) {
            guard let top = points[index], top.y > 0.8 else { continue }
            container.addChildNode(Self.segment(
                from: SunRoadGeometry.Point3(x: top.x, y: 0.1, z: top.z),
                to: top, radius: 0.09, material: postMaterial))
        }
    }

    /// « ⌂ n W » face caméra au-dessus de la maison (à la Helios).
    private func rebuildBadge(coordinator: Coordinator) {
        guard let container = coordinator.badgeNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        guard let homeWatts, homeWatts > 0.5 else { return }

        let text = SCNText(string: "⌂ " + Format.watts(homeWatts), extrusionDepth: 0)
        text.font = NSFont.systemFont(ofSize: Self.badgeTextSize, weight: .bold)
        text.flatness = 0.05
        text.firstMaterial?.lightingModel = .constant
        text.firstMaterial?.diffuse.contents = coordinator.scheme == .light
            ? Self.homeColor.blended(withFraction: 0.6, of: .black)
            : Self.homeColor.blended(withFraction: 0.4, of: .white)
        let node = SCNNode(geometry: text)
        let (minB, maxB) = text.boundingBox
        node.pivot = SCNMatrix4MakeTranslation((minB.x + maxB.x) / 2, minB.y, 0)
        node.position = SCNVector3(coordinator.house.x, coordinator.house.height + 6.5, coordinator.house.z)
        node.constraints = [SCNBillboardConstraint()]
        node.castsShadow = false
        container.addChildNode(node)
    }

    // MARK: - Le quartier (Overpass/OSM)

    private func rebuildBuildings(coordinator: Coordinator) {
        guard let container = coordinator.buildingsNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        coordinator.house = .placeholder
        let buildings = neighborhood.buildings
        guard !buildings.isEmpty else { return }
        let palette = SunRoadPalette(coordinator.scheme ?? .dark)

        // La maison = le bâtiment dont le centre est le plus proche de la
        // position configurée (dans un rayon plausible).
        let houseIndex = buildings.indices.min(by: {
            GeoProjection.distance(from: buildings[$0], originLat: latitude, originLon: longitude)
                < GeoProjection.distance(from: buildings[$1], originLat: latitude, originLon: longitude)
        }).flatMap { index in
            GeoProjection.distance(from: buildings[index], originLat: latitude, originLon: longitude) < 25
                ? index : nil
        }

        let neighborMaterial = SCNMaterial()
        neighborMaterial.lightingModel = .lambert
        neighborMaterial.diffuse.contents = palette.building
        let houseMaterial = SCNMaterial()
        // La maison porte la teinte « Maison » de toute l'app.
        houseMaterial.lightingModel = .lambert
        houseMaterial.diffuse.contents = Self.homeColor
        houseMaterial.emission.contents = Self.homeColor.blended(withFraction: 0.82, of: .black)

        for (index, building) in buildings.enumerated() {
            let path = NSBezierPath()
            path.flatness = 0.1
            for (i, point) in building.points.enumerated() {
                let m = GeoProjection.meters(lat: point.lat, lon: point.lon,
                                             originLat: latitude, originLon: longitude)
                let p = NSPoint(x: m.east, y: m.north)
                i == 0 ? path.move(to: p) : path.line(to: p)
            }
            path.close()
            if index == houseIndex {
                let box = path.bounds
                coordinator.house = .init(x: box.midX, z: -box.midY, halfWidth: box.width / 2, height: building.height)
            }

            let shape = SCNShape(path: path, extrusionDepth: CGFloat(building.height))
            shape.materials = [index == houseIndex ? houseMaterial : neighborMaterial]
            let node = SCNNode(geometry: shape)
            // L'extrusion SCNShape est le long de Z, centrée : basculer le plan
            // (est, nord) au sol — (e, n, t) → (e, t, -n) — puis poser au sol.
            node.eulerAngles.x = -.pi / 2
            node.position = SCNVector3(0, building.height / 2, 0)
            node.castsShadow = true
            node.name = "building-\(index)"   // hit-testing « Définir ma maison »
            container.addChildNode(node)
        }
    }

    /// Les routes : rubans plats posés juste au-dessus du sol (pas d'ombre
    /// portée), un disque à chaque sommet interne pour arrondir les virages.
    private func rebuildRoads(coordinator: Coordinator) {
        guard let container = coordinator.roadsNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        guard !neighborhood.roads.isEmpty else { return }

        let asphalt = SCNMaterial()
        asphalt.lightingModel = .lambert
        asphalt.diffuse.contents = SunRoadPalette(coordinator.scheme ?? .dark).road
        let footpath = SCNMaterial()
        footpath.lightingModel = .lambert
        footpath.diffuse.contents = SunRoadPalette(coordinator.scheme ?? .dark).footpath

        for road in neighborhood.roads {
            let material = road.footpath ? footpath : asphalt
            // Les chaussées au ras du sol, les chemins un cheveu au-dessus
            // pour éviter le z-fighting aux croisements.
            let y = road.footpath ? 0.10 : 0.07
            let projected = road.points.map {
                GeoProjection.meters(lat: $0.lat, lon: $0.lon, originLat: latitude, originLon: longitude)
            }
            for (a, b) in zip(projected, projected.dropFirst()) {
                let dx = b.east - a.east
                let dz = -(b.north - a.north)
                let length = (dx * dx + dz * dz).squareRoot()
                guard length > 0.1 else { continue }
                let slab = SCNBox(width: length, height: 0.06, length: road.width, chamferRadius: 0)
                slab.materials = [material]
                let node = SCNNode(geometry: slab)
                node.position = SCNVector3((a.east + b.east) / 2, y, (-a.north - b.north) / 2)
                node.eulerAngles.y = CGFloat(-atan2(dz, dx))
                node.castsShadow = false
                container.addChildNode(node)
            }
            for point in projected.dropFirst().dropLast() {
                let disc = SCNCylinder(radius: road.width / 2, height: 0.06)
                disc.materials = [material]
                let node = SCNNode(geometry: disc)
                node.position = SCNVector3(point.east, y, -point.north)
                node.castsShadow = false
                container.addChildNode(node)
            }
        }
    }

    // MARK: - Arc du jour

    private func rebuildSunArc(coordinator: Coordinator) {
        guard let arc = coordinator.arcNode else { return }
        arc.childNodes.forEach { $0.removeFromParentNode() }

        let track = SunCalc.track(on: date, latitude: latitude, longitude: longitude, stepMinutes: 10)
            .filter { $0.elevation > -1 }
        guard track.count > 1 else { return }

        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = Self.solarColor.withAlphaComponent(0.55)

        // Polyline en segments cylindriques (les primitives .line font 1 px).
        var previous = SunRoadGeometry.domePoint(azimuth: track[0].azimuth,
                                                elevation: track[0].elevation,
                                                radius: Self.domeRadius)
        for position in track.dropFirst() {
            let current = SunRoadGeometry.domePoint(azimuth: position.azimuth,
                                                   elevation: position.elevation,
                                                   radius: Self.domeRadius)
            arc.addChildNode(Self.segment(from: previous, to: current, radius: 0.22, material: material))
            previous = current
        }

        // Un repère par heure pleine, pour lire l'échelle du temps.
        let calendar = Calendar.current
        for position in track where calendar.component(.minute, from: position.date) < 10 {
            let dot = SCNSphere(radius: 0.6)
            dot.firstMaterial?.lightingModel = .constant
            dot.firstMaterial?.diffuse.contents = Self.solarColor
            let node = SCNNode(geometry: dot)
            let p = SunRoadGeometry.domePoint(azimuth: position.azimuth,
                                             elevation: position.elevation,
                                             radius: Self.domeRadius)
            node.position = SCNVector3(p.x, p.y, p.z)
            node.castsShadow = false
            arc.addChildNode(node)
        }
    }

    private static func segment(from a: SunRoadGeometry.Point3, to b: SunRoadGeometry.Point3,
                                radius: Double, material: SCNMaterial) -> SCNNode {
        let dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z
        let length = (dx * dx + dy * dy + dz * dz).squareRoot()
        let cylinder = SCNCylinder(radius: radius, height: length)
        cylinder.materials = [material]
        let node = SCNNode(geometry: cylinder)
        node.position = SCNVector3((a.x + b.x) / 2, (a.y + b.y) / 2, (a.z + b.z) / 2)
        // Orienter l'axe Y du cylindre le long du segment.
        let up = SCNVector3(0, 1, 0)
        let dir = SCNVector3(dx / length, dy / length, dz / length)
        let dot = max(-1, min(1, Double(up.x * dir.x + up.y * dir.y + up.z * dir.z)))
        let axis = SCNVector3(up.y * dir.z - up.z * dir.y,
                              up.z * dir.x - up.x * dir.z,
                              up.x * dir.y - up.y * dir.x)
        let axisLength = Double(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z).squareRoot()
        if axisLength > 1e-6 {
            node.rotation = SCNVector4(axis.x / CGFloat(axisLength),
                                       axis.y / CGFloat(axisLength),
                                       axis.z / CGFloat(axisLength),
                                       CGFloat(acos(dot)))
        }
        node.castsShadow = false
        return node
    }

    // MARK: - Champs de panneaux

    /// Les champs, à l'endroit désigné ; sinon supposés sur le toit de la maison.
    private func rebuildPanels(coordinator: Coordinator, glow: Double) {
        guard let container = coordinator.panelsNode else { return }
        container.childNodes.forEach { $0.removeFromParentNode() }
        coordinator.panelAnchors = []

        let house = coordinator.house
        let sizes = arrays.map { array -> (width: Double, depth: Double) in
            let area = SunRoadGeometry.panelArea(peakWatts: array.peakWatts)
            let width = (area * 1.7).squareRoot()
            return (width, area / width)
        }
        let unplaced = zip(arrays, sizes).filter { $0.0.placement == nil }.map(\.1.width)
        var offsetX = -(unplaced.reduce(0, +) + 1.5 * Double(max(unplaced.count - 1, 0))) / 2
        for (array, size) in zip(arrays, sizes) {
            let base: SCNVector3
            if let place = array.placement {
                let m = GeoProjection.meters(lat: place.latitude, lon: place.longitude,
                                             originLat: latitude, originLon: longitude)
                base = SCNVector3(m.east, place.height, -m.north)
            } else {
                base = SCNVector3(Double(house.x) + offsetX + size.width / 2, Double(house.height), Double(house.z))
                offsetX += size.width + 1.5
            }

            let panel = SCNBox(width: CGFloat(size.width), height: 0.14, length: CGFloat(size.depth), chamferRadius: 0.03)
            panel.firstMaterial?.diffuse.contents = NSColor(srgbRed: 0.08, green: 0.12, blue: 0.24, alpha: 1)
            panel.firstMaterial?.specular.contents = NSColor.white
            panel.firstMaterial?.emission.contents = NSColor.black.blended(withFraction: 0.65 * glow, of: Self.solarColor)
            let node = SCNNode(geometry: panel)
            // Orientation réelle : le bord bas du champ regarde son azimut.
            // Relevé de sa demi-hauteur pour reposer sur son support.
            let holder = SCNNode()
            holder.eulerAngles.y = CGFloat(-(array.azimuth - 180) * .pi / 180)
            node.eulerAngles.x = CGFloat(array.tilt * .pi / 180)
            node.position = SCNVector3(0, 0.25 + size.depth / 2 * sin(array.tilt * .pi / 180), 0)
            node.castsShadow = true
            holder.addChildNode(node)
            holder.position = base
            container.addChildNode(holder)
            coordinator.panelAnchors.append(base)
        }
    }

    // MARK: - Position du soleil et lumière

    private func updateSun(coordinator: Coordinator) {
        let ephemeris = SunCalc.compute(at: date, latitude: latitude, longitude: longitude)
        let elevation = ephemeris.elevation
        let factor = SunRoadGeometry.daylightFactor(elevation: elevation)

        let p = SunRoadGeometry.domePoint(azimuth: ephemeris.azimuth,
                                         elevation: max(elevation, 0),
                                         radius: Self.domeRadius)
        coordinator.sunNode?.position = SCNVector3(p.x, p.y, p.z)
        coordinator.sunNode?.isHidden = elevation <= 0
        coordinator.sunLightNode?.position = SCNVector3(p.x, p.y, p.z)
        // Les nuages voilent la lumière directe (ombres plus douces via
        // l'intensité) et grisent légèrement l'ambiance.
        let cloud = min(max(cloudCover, 0), 1)
        coordinator.sunLight?.intensity = elevation > 0 ? (450 + 650 * factor) * (1 - 0.55 * cloud) : 0
        coordinator.ambientLight?.intensity = (190 + 330 * factor) * (1 - 0.15 * cloud)

        // Ciel en dégradé ; la brume prend la couleur de l'horizon.
        let palette = SunRoadPalette(coordinator.scheme ?? .dark)
        let sky = palette.sky(daylight: factor, cloud: cloud)
        let skyKey = "\(coordinator.scheme == .light)-\(Int(factor * 60))-\(Int(cloud * 20))"
        guard coordinator.skyKey != skyKey else { return }
        coordinator.skyKey = skyKey
        coordinator.scene?.background.contents = SunRoadPalette.gradient(top: sky.top, bottom: sky.horizon)
        coordinator.scene?.fogColor = sky.horizon
    }

    // MARK: - Coordinator

    /// La maison dans la scène : centre, demi-largeur est-ouest, hauteur.
    struct House {
        var x: CGFloat
        var z: CGFloat
        var halfWidth: CGFloat
        var height: CGFloat
        static let placeholder = House(x: 0, z: 0, halfWidth: 4.5, height: 5)
    }

    final class Coordinator {
        weak var view: SCNView?
        var scene: SCNScene?
        var sunNode: SCNNode?
        var sunLight: SCNLight?
        var sunLightNode: SCNNode?
        var ambientLight: SCNLight?
        var arcNode: SCNNode?
        var panelsNode: SCNNode?
        var buildingsNode: SCNNode?
        var roadsNode: SCNNode?
        var compassNode: SCNNode?
        var placeholderHouse: SCNNode?
        var flowsNode: SCNNode?
        var energyPropsNode: SCNNode?
        var ribbonNode: SCNNode?
        var consumptionNode: SCNNode?
        var badgeNode: SCNNode?
        var badgeKey = Int.min
        var arcKey = ""
        var originKey = ""
        var arraysKey: [PanelArray] = []
        var neighborhoodKey = SunRoadNeighborhood.empty
        var flowsKey: SunRoadFlows?
        var panelsKey = ""
        var skyKey = ""
        var scheme: ColorScheme?
        var groundMaterial: SCNMaterial?
        var cardinalMaterial: SCNMaterial?
        var batteryBox: SCNNode?
        var house = House.placeholder
        var panelAnchors: [SCNVector3] = []
        var reduceMotionKey = false
        var ribbonKey = ""
        var ribbonCorrection = SolarCorrection.none
    }
}

/// SCNView qui sait désigner un bâtiment au clic (mode « Définir ma
/// maison »). Avec `allowsCameraControl`, les gesture recognizers internes
/// de SCNView passent avant `mouseDown` — on ajoute donc notre propre
/// NSClickGestureRecognizer, qui coexiste avec l'orbite (elle utilise le
/// drag, pas le clic).
final class PickableSCNView: SCNView {
    var picking = SunRoadPicking.none
    var onPickBuilding: ((Int) -> Void)?
    var onPickPlace: ((UUID, Double, Double, Double) -> Void)?
    /// Caméra dont le champ s'ouvre quand la vue se resserre (inspecteur
    /// ouvert), pour garder le lever et le coucher dans le cadre.
    weak var framedCamera: SCNCamera?

    override func layout() {
        super.layout()
        guard let framedCamera, bounds.height > 0, bounds.width > 0 else { return }
        let vertical = 2 * atan(tan(34 * .pi / 180) * bounds.height / bounds.width) * 180 / .pi
        framedCamera.fieldOfView = min(max(vertical, 46), 72)
    }

    private var clickInstalled = false

    func installClickRecognizer() {
        guard !clickInstalled else { return }
        clickInstalled = true
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(handleClick(_:))))
    }

    @objc private func handleClick(_ recognizer: NSClickGestureRecognizer) {
        let point = recognizer.location(in: self)
        switch picking {
        case .none:
            return
        case .house:
            guard let node = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first?.node,
                  let name = buildingName(of: node),
                  let index = Int(name.dropFirst("building-".count)) else { return }
            onPickBuilding?(index)
        case .panels(let id):
            // Le sol ou un bâtiment ; panneaux, billes et arc ne comptent pas.
            let hits = hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            guard let hit = hits.first(where: { buildingName(of: $0.node) != nil || $0.node.name == "ground" })
            else { return }
            let p = hit.worldCoordinates
            // Un clic sur un mur désigne le toit au-dessus.
            let height = buildingName(of: hit.node) == nil ? 0 : Double(hit.node.worldPosition.y) * 2
            onPickPlace?(id, Double(p.x), Double(-p.z), height)
        }
    }

    /// Remonte la hiérarchie jusqu'au nœud nommé `building-<i>`.
    private func buildingName(of node: SCNNode) -> String? {
        var current: SCNNode? = node
        while let candidate = current {
            if let name = candidate.name, name.hasPrefix("building-") { return name }
            current = candidate.parent
        }
        return nil
    }
}
