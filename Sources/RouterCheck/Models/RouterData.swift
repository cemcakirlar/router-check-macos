import Foundation

public struct RouterData: Codable, Sendable {
    public var lte_rsrp: String?
    public var sinr: String?
    public var cell_id: String?
    public var Z_dl_earfcn: String?
    public var monthly_rx_bytes: String?
    public var monthly_tx_bytes: String?
    public var monthly_time: String?
    public var network_provider: String?
    public var network_type: String?
    public var realtime_rx_thrpt: String?
    public var realtime_tx_thrpt: String?
    public var wan_ipaddr: String?
    public var ppp_status: String?
    public var lan_ipaddr: String?
    public var lan_netmask: String?
    public var dhcpEnabled: String?
    public var mac_address: String?
    public var imei: String?
    public var cr_version: String?
    public var hardware_version: String?
    public var msisdn: String?
    public var sms_unread_num: String?
    public var wifi_access_sta_num: String?
    public var net_select: String?
    public var ip_addr_web: String?
    public var wa_version: String?
    public var realtime_rx_bytes: String?
    public var realtime_tx_bytes: String?
    public var result: String?

    public init(
        lte_rsrp: String? = nil,
        sinr: String? = nil,
        cell_id: String? = nil,
        Z_dl_earfcn: String? = nil,
        monthly_rx_bytes: String? = nil,
        monthly_tx_bytes: String? = nil,
        monthly_time: String? = nil,
        network_provider: String? = nil,
        network_type: String? = nil,
        realtime_rx_thrpt: String? = nil,
        realtime_tx_thrpt: String? = nil,
        wan_ipaddr: String? = nil,
        ppp_status: String? = nil,
        lan_ipaddr: String? = nil,
        lan_netmask: String? = nil,
        dhcpEnabled: String? = nil,
        mac_address: String? = nil,
        imei: String? = nil,
        cr_version: String? = nil,
        hardware_version: String? = nil,
        msisdn: String? = nil,
        sms_unread_num: String? = nil,
        wifi_access_sta_num: String? = nil,
        net_select: String? = nil,
        ip_addr_web: String? = nil,
        wa_version: String? = nil,
        realtime_rx_bytes: String? = nil,
        realtime_tx_bytes: String? = nil,
        result: String? = nil
    ) {
        self.lte_rsrp = lte_rsrp
        self.sinr = sinr
        self.cell_id = cell_id
        self.Z_dl_earfcn = Z_dl_earfcn
        self.monthly_rx_bytes = monthly_rx_bytes
        self.monthly_tx_bytes = monthly_tx_bytes
        self.monthly_time = monthly_time
        self.network_provider = network_provider
        self.network_type = network_type
        self.realtime_rx_thrpt = realtime_rx_thrpt
        self.realtime_tx_thrpt = realtime_tx_thrpt
        self.wan_ipaddr = wan_ipaddr
        self.ppp_status = ppp_status
        self.lan_ipaddr = lan_ipaddr
        self.lan_netmask = lan_netmask
        self.dhcpEnabled = dhcpEnabled
        self.mac_address = mac_address
        self.imei = imei
        self.cr_version = cr_version
        self.hardware_version = hardware_version
        self.msisdn = msisdn
        self.sms_unread_num = sms_unread_num
        self.wifi_access_sta_num = wifi_access_sta_num
        self.net_select = net_select
        self.ip_addr_web = ip_addr_web
        self.wa_version = wa_version
        self.realtime_rx_bytes = realtime_rx_bytes
        self.realtime_tx_bytes = realtime_tx_bytes
        self.result = result
    }

    private enum CodingKeys: String, CodingKey {
        case lte_rsrp
        case sinr
        case cell_id
        case Z_dl_earfcn
        case monthly_rx_bytes
        case monthly_tx_bytes
        case monthly_time
        case network_provider
        case network_type
        case realtime_rx_thrpt
        case realtime_tx_thrpt
        case wan_ipaddr
        case ppp_status
        case lan_ipaddr
        case lan_netmask
        case dhcpEnabled
        case mac_address
        case imei
        case cr_version
        case hardware_version
        case msisdn
        case sms_unread_num
        case wifi_access_sta_num
        case net_select
        case ip_addr_web
        case wa_version
        case realtime_rx_bytes
        case realtime_tx_bytes
        case result
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.lte_rsrp = container.decodeLossyString(forKey: .lte_rsrp)
        self.sinr = container.decodeLossyString(forKey: .sinr)
        self.cell_id = container.decodeLossyString(forKey: .cell_id)
        self.Z_dl_earfcn = container.decodeLossyString(forKey: .Z_dl_earfcn)
        self.monthly_rx_bytes = container.decodeLossyString(forKey: .monthly_rx_bytes)
        self.monthly_tx_bytes = container.decodeLossyString(forKey: .monthly_tx_bytes)
        self.monthly_time = container.decodeLossyString(forKey: .monthly_time)
        self.network_provider = container.decodeLossyString(forKey: .network_provider)
        self.network_type = container.decodeLossyString(forKey: .network_type)
        self.realtime_rx_thrpt = container.decodeLossyString(forKey: .realtime_rx_thrpt)
        self.realtime_tx_thrpt = container.decodeLossyString(forKey: .realtime_tx_thrpt)
        self.wan_ipaddr = container.decodeLossyString(forKey: .wan_ipaddr)
        self.ppp_status = container.decodeLossyString(forKey: .ppp_status)
        self.lan_ipaddr = container.decodeLossyString(forKey: .lan_ipaddr)
        self.lan_netmask = container.decodeLossyString(forKey: .lan_netmask)
        self.dhcpEnabled = container.decodeLossyString(forKey: .dhcpEnabled)
        self.mac_address = container.decodeLossyString(forKey: .mac_address)
        self.imei = container.decodeLossyString(forKey: .imei)
        self.cr_version = container.decodeLossyString(forKey: .cr_version)
        self.hardware_version = container.decodeLossyString(forKey: .hardware_version)
        self.msisdn = container.decodeLossyString(forKey: .msisdn)
        self.sms_unread_num = container.decodeLossyString(forKey: .sms_unread_num)
        self.wifi_access_sta_num = container.decodeLossyString(forKey: .wifi_access_sta_num)
        self.net_select = container.decodeLossyString(forKey: .net_select)
        self.ip_addr_web = container.decodeLossyString(forKey: .ip_addr_web)
        self.wa_version = container.decodeLossyString(forKey: .wa_version)
        self.realtime_rx_bytes = container.decodeLossyString(forKey: .realtime_rx_bytes)
        self.realtime_tx_bytes = container.decodeLossyString(forKey: .realtime_tx_bytes)
        self.result = container.decodeLossyString(forKey: .result)
    }

    public var rsrpValue: Int? {
        guard let s = lte_rsrp, let val = Int(s) else { return nil }
        return val
    }

    public var sinrValue: Double? {
        guard let s = sinr, let val = Double(s) else { return nil }
        return val
    }

    /// Speed in bits per second (bytes/sec * 8)
    public var dlSpeedBps: Double? {
        guard let s = realtime_rx_thrpt, let val = Double(s) else { return nil }
        return val * 8
    }

    /// Speed in bits per second (bytes/sec * 8)
    public var ulSpeedBps: Double? {
        guard let s = realtime_tx_thrpt, let val = Double(s) else { return nil }
        return val * 8
    }

    public var sessionRxBytes: Int64? {
        guard let s = realtime_rx_bytes, let val = Int64(s) else { return nil }
        return val
    }

    public var sessionTxBytes: Int64? {
        guard let s = realtime_tx_bytes, let val = Int64(s) else { return nil }
        return val
    }

    public var sessionTotalBytes: Int64? {
        let rx = sessionRxBytes ?? 0
        let tx = sessionTxBytes ?? 0
        let total = rx + tx
        return total > 0 ? total : nil
    }

    public var monthlyTotalBytes: Int64? {
        let rx = Int64(monthly_rx_bytes ?? "") ?? 0
        let tx = Int64(monthly_tx_bytes ?? "") ?? 0
        let total = rx + tx
        return total > 0 ? total : nil
    }

    public var isPppConnected: Bool {
        guard let status = ppp_status?.lowercased() else { return false }
        return status.contains("connected") && !status.contains("disconnected")
    }

    public var isPppDisconnected: Bool {
        guard let status = ppp_status?.lowercased() else { return false }
        return status.contains("disconnected")
    }

    public var formattedLanIp: String {
        if let lan = lan_ipaddr, !lan.isEmpty { return lan }
        if let web = ip_addr_web, !web.isEmpty { return web }
        return "--"
    }

    /// True when the decoded payload contains no provider or core device/cellular fields,
    /// indicating an empty unauthenticated response rather than a connected router omitting `network_provider`.
    public var looksUnauthenticated: Bool {
        let fields: [String?] = [
            network_provider,
            hardware_version,
            cr_version,
            wa_version,
            network_type,
            ppp_status,
            cell_id,
            lte_rsrp,
            wan_ipaddr,
            lan_ipaddr,
            imei
        ]
        return fields.allSatisfy { value in
            value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        }
    }
}

private extension KeyedDecodingContainer {
    func decodeLossyString(forKey key: Key) -> String? {
        guard contains(key) else { return nil }
        if (try? decodeNil(forKey: key)) == true {
            return nil
        }
        if let stringValue = try? decode(String.self, forKey: key) {
            return stringValue
        }
        if let boolValue = try? decode(Bool.self, forKey: key) {
            return boolValue ? "true" : "false"
        }
        if let intValue = try? decode(Int64.self, forKey: key) {
            return String(intValue)
        }
        if let doubleValue = try? decode(Double.self, forKey: key) {
            return doubleValue.isFinite ? String(doubleValue) : nil
        }
        // Unexpected nested objects or arrays decode as nil instead of failing the whole payload.
        return nil
    }
}
