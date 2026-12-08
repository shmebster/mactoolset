import Darwin

/// 64-битные счётчики трафика интерфейса через `sysctl(net.link.generic.ifdata)` — root не нужен.
/// (`NET_RT_IFLIST2` для обычного пользователя обрезает их до 32 бит.)
enum InterfaceCounters {
    static func bytes(of interface: String) -> (received: UInt64, sent: UInt64)? {
        let index = if_nametoindex(interface)
        guard index != 0 else { return nil }

        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        var data = ifmibdata()
        var length = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, UInt32(mib.count), &data, &length, nil, 0) == 0 else { return nil }
        return (data.ifmd_data.ifi_ibytes, data.ifmd_data.ifi_obytes)
    }
}
