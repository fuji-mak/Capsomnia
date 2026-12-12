import AppKit
import CoreLocation
import CoreWLAN
import Network
import LocalAuthentication
import Security

// Hotspot behavior and login Keychain prompt handling adapt Insomnia's MIT source.
// The full notice is bundled as Insomnia-MIT-LICENSE.
/// All Capsomnia Keychain calls, including explicit edits, share this queue because
/// the login Keychain prompt switch is process-wide. Query UI flags alone do not cover it.
final class HotspotPasswordStore {
    struct Operations {
        var getPrompts: () -> (OSStatus, Bool)
        var setPrompts: (Bool) -> OSStatus
        var read: ([String: Any]) -> (OSStatus, Data?)
        var update: ([String: Any], [String: Any]) -> OSStatus
        var add: ([String: Any]) -> OSStatus
        var delete: ([String: Any]) -> OSStatus

        private static func loginQuery(_ attributes: [String: Any], inserting: Bool = false) -> CFDictionary? {
            let path = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Keychains/login.keychain-db").path
            var keychain: SecKeychain?
            guard SecKeychainOpen(path, &keychain) == errSecSuccess, let keychain else { return nil }
            var query = attributes
            if inserting { query[kSecUseKeychain as String] = keychain }
            else { query[kSecMatchSearchList as String] = [keychain] }
            return query as CFDictionary
        }

        static let system = Operations(
            getPrompts: {
                var enabled = DarwinBoolean(false)
                let status = SecKeychainGetUserInteractionAllowed(&enabled)
                return (status, enabled.boolValue)
            },
            setPrompts: { SecKeychainSetUserInteractionAllowed($0) },
            read: { query in
                guard let query = loginQuery(query) else { return (errSecNotAvailable, nil) }
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query, &result)
                return (status, result as? Data)
            },
            update: { query, attributes in
                guard let query = loginQuery(query) else { return errSecNotAvailable }
                return SecItemUpdate(query, attributes as CFDictionary)
            },
            add: { attributes in
                guard let query = loginQuery(attributes, inserting: true) else { return errSecNotAvailable }
                return SecItemAdd(query, nil)
            },
            delete: { attributes in
                guard let query = loginQuery(attributes) else { return errSecNotAvailable }
                return SecItemDelete(query)
            }
        )
    }

    private static let queue = DispatchQueue(label: "com.github.fuji-mak.capsomnia.hotspot-keychain")
    private let operations: Operations
    private let service: String

    init(service: String = "com.github.fuji-mak.capsomnia.hotspot", operations: Operations = .system) {
        self.service = service
        self.operations = operations
    }

    private func query(_ ssid: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: ssid]
    }

    private func withPrompts(_ allowed: Bool, operation: () -> Bool) -> Bool {
        let (status, previous) = operations.getPrompts()
        guard status == errSecSuccess else { return false }
        let changed = operations.setPrompts(allowed) == errSecSuccess
        let succeeded = changed && operation()
        let restored = operations.setPrompts(previous) == errSecSuccess
        return succeeded && restored
    }

    func read(_ ssid: String, permit: HotspotJoinPermit, completion: @escaping (HotspotPasswordRead) -> Void) {
        Self.queue.async { [self] in
            var result: HotspotPasswordRead = .unreadable
            guard permit.canProceed else {
                DispatchQueue.main.async { completion(result) }
                return
            }
            let succeeded = withPrompts(false) {
                guard permit.canProceed else { return false }
                var query = self.query(ssid)
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                let context = LAContext()
                context.interactionNotAllowed = true
                query[kSecUseAuthenticationContext as String] = context
                let (status, data) = operations.read(query)
                if status == errSecItemNotFound { result = .missing; return true }
                guard status == errSecSuccess, let data,
                      let password = String(data: data, encoding: .utf8), !password.isEmpty else { return false }
                result = .password(password)
                return true
            }
            let answer = succeeded ? result : .unreadable
            DispatchQueue.main.async { completion(answer) }
        }
    }

    /// Only an explicit Settings action may write or delete. An unreadable item is
    /// never removed to bypass access controls, including after a duplicate-item error.
    func save(_ password: String, ssid: String, completion: @escaping (Bool) -> Void) {
        guard !ssid.isEmpty, !password.isEmpty else { completion(false); return }
        Self.queue.async { [self] in
            let succeeded = withPrompts(true) {
                let query = self.query(ssid)
                let attributes = [kSecValueData as String: Data(password.utf8)]
                let status = operations.update(query, attributes)
                if status == errSecSuccess { return true }
                guard status == errSecItemNotFound else { return false }
                return operations.add(query.merging(attributes) { _, new in new }) == errSecSuccess
            }
            DispatchQueue.main.async { completion(succeeded) }
        }
    }

    func forget(ssid: String, completion: @escaping (Bool) -> Void) {
        guard !ssid.isEmpty else { completion(false); return }
        Self.queue.async { [self] in
            let succeeded = withPrompts(true) {
                let status = operations.delete(query(ssid))
                return status == errSecSuccess || status == errSecItemNotFound
            }
            DispatchQueue.main.async { completion(succeeded) }
        }
    }
}

final class HotspotJoinWorker {
    typealias Scan = (String, String) -> Result<() throws -> Void, ScanFailure>
    enum ScanFailure: Error { case interfaceUnavailable, targetNotVisible, failed }
    private let queue = DispatchQueue(label: "com.github.fuji-mak.capsomnia.hotspot-join")
    private let scan: Scan

    init(scan: @escaping Scan = HotspotJoinWorker.scanWiFi) { self.scan = scan }

    private static func scanWiFi(ssid: String, password: String) -> Result<() throws -> Void, ScanFailure> {
        guard let interface = CWWiFiClient.shared().interface() else { return .failure(.interfaceUnavailable) }
        do {
            // Use the filtered result even if Location Services redacts CWNetwork.ssid.
            let networks = try interface.scanForNetworks(withSSID: Data(ssid.utf8))
            guard let network = networks.first else { return .failure(.targetNotVisible) }
            return .success { try interface.associate(to: network, password: password) }
        } catch { return .failure(.failed) }
    }

    func join(ssid: String, password: String, permit: HotspotJoinPermit,
              completion: @escaping (HotspotJoinResult, HotspotScanOutcome) -> Void) {
        queue.async { [scan] in
            func complete(_ result: HotspotJoinResult, _ outcome: HotspotScanOutcome) {
                DispatchQueue.main.async { completion(result, outcome) }
            }

            guard permit.canProceed else { complete(.cancelled, .notRun); return }
            switch scan(ssid, password) {
            case .success(let associate):
                guard permit.canProceed else { complete(.cancelled, .found); return }
                do {
                    try associate()
                    complete(.associated, .found)
                } catch {
                    let code = (error as NSError).code
                    let result: HotspotJoinResult =
                        [CWErr.cwInvalidPMKErr.rawValue, CWErr.cwChallengeFailureErr.rawValue].contains(code)
                        ? .credentialsRejected : .failed
                    complete(result, .found)
                }
            case .failure(.targetNotVisible):
                complete(permit.canProceed ? .targetNotVisible : .cancelled, .notFound)
            case .failure(.interfaceUnavailable):
                complete(permit.canProceed ? .interfaceUnavailable : .cancelled, .notRun)
            case .failure(.failed):
                complete(permit.canProceed ? .failed : .cancelled, .failed)
            }
        }
    }
}

private final class HotspotLocationPermission: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onChange: (() -> Void)?
    override init() { super.init(); manager.delegate = self }
    var allowed: Bool { CLLocationManager.locationServicesEnabled() && manager.authorizationStatus == .authorizedAlways }
    func request() { manager.requestWhenInUseAuthorization() }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { onChange?() }
}

final class HotspotWiFiPath {
    private let lock = NSLock()
    private var monitor: NWPathMonitor?

    // Called by both main and worker queues, including immediately before association.
    var shouldSuppressJoin: Bool {
        lock.lock()
        let current = monitor
        lock.unlock()
        guard current?.currentPath.status == .unsatisfied,
              let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() else { return true }
        return wifi.ssidData() != nil || DefaultRoute.current().interface != nil
    }

    func start(ssid: String, update: @escaping (HotspotPath) -> Void) -> (() -> Void) {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "com.github.fuji-mak.capsomnia.default-path")
        lock.lock()
        self.monitor = monitor
        lock.unlock()
        let target = Data(ssid.utf8)
        var previous: HotspotPath?
        func sample(_ path: NWPath) {
            let state: HotspotPath
            if let wifi = CWWiFiClient.shared().interface(), wifi.powerOn() {
                switch path.status {
                case .satisfied where path.usesInterfaceType(.wifi):
                    state = HotspotPath.classifyWiFi(matchesTarget: wifi.ssidData().map { $0 == target },
                        route: .current(), interface: wifi.interfaceName)
                case .satisfied: state = .otherRoute
                case .unsatisfied:
                    let route = DefaultRoute.current()
                    let matchesTarget = wifi.ssidData().map { $0 == target }
                    if let interface = route.interface, interface != wifi.interfaceName {
                        state = .otherRoute
                    } else if route.interface != nil || matchesTarget != nil {
                        let classified = HotspotPath.classifyWiFi(matchesTarget: matchesTarget,
                            route: route, interface: wifi.interfaceName)
                        // NWPath and the Wi-Fi route can update in either order.
                        // Keep an identified ordinary Wi-Fi origin until its route clears.
                        state = classified == .unknown && previous == .ordinaryWiFi
                            ? .ordinaryWiFi : classified
                    } else {
                        state = .offline
                    }
                default: state = .unknown
                }
            } else { state = .radioOff }
            previous = state
            // The service deduplicates samples. A preflight check can invalidate
            // its last sample even when the route recovers between monitor updates.
            DispatchQueue.main.async { update(state) }
        }
        monitor.pathUpdateHandler = { sample($0) }
        monitor.start(queue: queue)
        // Roaming and radio power changes need not change the default NWPath.
        let refresh = DispatchSource.makeTimerSource(queue: queue)
        refresh.schedule(deadline: .now() + 3, repeating: 3, leeway: .milliseconds(500))
        refresh.setEventHandler { sample(monitor.currentPath) }
        refresh.resume()
        return {
            self.lock.lock()
            self.monitor = nil
            self.lock.unlock()
            monitor.cancel()
            refresh.cancel()
        }
    }
}

final class HotspotReconnectController {
    private let passwords = HotspotPasswordStore()
    private let location = HotspotLocationPermission()
    private let path = HotspotWiFiPath()
    let service: HotspotReconnectService

    init(log: @escaping (String) -> Void, onStatus: @escaping (HotspotReconnectStatus) -> Void) {
        let worker = HotspotJoinWorker()
        let passwords = self.passwords
        let location = self.location
        let path = self.path
        service = HotspotReconnectService(dependencies: HotspotReconnectDependencies(
            startPath: { path.start(ssid: $0, update: $1) },
            pathIsHealthy: { path.shouldSuppressJoin },
            log: log,
            locationAllowed: { location.allowed },
            readPassword: { passwords.read($0, permit: $1, completion: $2) },
            join: { ssid, password, permit, completion in
                worker.join(ssid: ssid, password: password, permit: permit, completion: completion)
            }
        ), onStatus: onStatus)
        location.onChange = { [weak service] in service?.invalidateCredentialsOrPermission() }
    }

    func requestLocation() { location.request() }
    func savePassword(_ password: String, ssid: String, completion: @escaping (Bool) -> Void) {
        service.invalidateCredentialsOrPermission()
        passwords.save(password, ssid: ssid) { [weak self] succeeded in
            self?.service.invalidateCredentialsOrPermission()
            completion(succeeded)
        }
    }
    func forgetPassword(ssid: String, completion: @escaping (Bool) -> Void) {
        service.invalidateCredentialsOrPermission()
        passwords.forget(ssid: ssid) { [weak self] succeeded in
            self?.service.invalidateCredentialsOrPermission()
            completion(succeeded)
        }
    }
    static func openLocationSettings() { open("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") }
    static func openWiFiSettings() { open("x-apple.systempreferences:com.apple.wifi-settings-extension") }
    private static func open(_ target: String) {
        if let url = URL(string: target) { NSWorkspace.shared.open(url) }
    }
}
