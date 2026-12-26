import NIOCore

enum LocalAddress {
    /// The addresses other devices on the same network can use to reach this Mac.
    ///
    /// Leaves out loopback, addresses the Mac gave itself because no network answered, and
    /// tunnels such as a VPN.
    static func reachable() throws -> [String] {
        try System.enumerateDevices().compactMap { device in
            guard device.pointToPointDestinationAddress == nil,
                  let address = device.address, address.protocol == .inet,
                  let text = address.ipAddress, !text.hasPrefix("127."), !text.hasPrefix("169.254.")
            else { return nil }
            return text
        }
    }
}
