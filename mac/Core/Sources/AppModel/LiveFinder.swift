import Core
import Foundation

/// Knows where the phone is from the line it keeps open, and otherwise searches the network.
///
/// On some Wi-Fi networks a search gets no answer, although both devices can reach each other.
public struct LiveFinder: PhoneFinder {
    private let live: LivePhone
    private let search: any PhoneFinder

    public init(live: LivePhone, search: any PhoneFinder = BonjourFinder()) {
        self.live = live
        self.search = search
    }

    public func look(for phone: Fingerprint) -> AsyncStream<PhoneSighting> {
        let events = live.events()
        return AsyncStream { sightings in
            let line = Task {
                for await event in events {
                    switch event {
                    case .here(let address): sightings.yield(.found(address))
                    case .gone: sightings.yield(.lost)
                    case .drag, .unpaired, .anywhere, .battery, .input: continue
                    }
                }
            }
            let searching = Task {
                // While the line is open, whatever the search finds or misses does not matter.
                for await sighting in search.look(for: phone) where live.address == nil {
                    sightings.yield(sighting)
                }
            }
            sightings.onTermination = { _ in
                line.cancel()
                searching.cancel()
            }
        }
    }
}
