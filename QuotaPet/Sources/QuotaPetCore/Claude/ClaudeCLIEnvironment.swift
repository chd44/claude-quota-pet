import CFNetwork
import Foundation

/// 启动官方 Claude CLI 时给它的环境变量：几个普通的系统变量，加上代理地址。
/// 官方 CLI 只认环境变量（或它自己 settings.json）里的代理，不看 macOS 的系统代理；从访达或登录项打开的 App
/// 又拿不到终端里 export 的那些。不替它带上，靠代理上网的人就一直读不到额度。
/// 只读代理的开关、地址和端口；代理的账号密码在钥匙串里，不读。
public enum ClaudeCLIEnvironment {
    static let ordinary = ["HOME", "PATH", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL"]
    /// 官方 CLI 认的代理变量（https://code.claude.com/docs/en/network-config）
    static let proxyNames = ["https_proxy", "HTTPS_PROXY", "http_proxy", "HTTP_PROXY"]
    static let bypassNames = ["no_proxy", "NO_PROXY"]
    /// 查额度要连的地址：由系统判断连它该走哪个代理，用户在系统里排除了它就不走
    static let endpoint = URL(string: "https://api.anthropic.com")!

    /// 每次查询时现读系统设置：用户中途开关代理，下一次就跟着变
    public static func current() -> [String: String] {
        make(inherited: ProcessInfo.processInfo.environment,
             systemProxy: CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] ?? [:])
    }

    public static func make(inherited: [String: String], systemProxy: [String: Any]) -> [String: String] {
        var environment: [String: String] = [:]
        for key in ordinary { environment[key] = inherited[key] }
        environment["TERM"] = "xterm-256color"
        for key in proxyNames + bypassNames {
            if let value = inherited[key], !value.isEmpty { environment[key] = value }
        }
        // 从终端启动、已经设了代理的，以终端的为准
        if !proxyNames.contains(where: { environment[$0] != nil }), let proxy = proxyURL(systemProxy) {
            environment["HTTPS_PROXY"] = proxy
        }
        return environment
    }

    /// 系统设置里连 endpoint 该用的 HTTP 代理。SOCKS（官方 CLI 不支持）和自动配置脚本（要先下载脚本）都当没有
    static func proxyURL(_ settings: [String: Any]) -> String? {
        let candidates = CFNetworkCopyProxiesForURL(endpoint as CFURL, settings as CFDictionary)
            .takeRetainedValue() as? [[String: Any]] ?? []
        for proxy in candidates {
            guard let type = proxy[kCFProxyTypeKey as String] as? String,
                  type == kCFProxyTypeHTTPS as String || type == kCFProxyTypeHTTP as String,
                  let host = proxy[kCFProxyHostNameKey as String] as? String,
                  let port = (proxy[kCFProxyPortNumberKey as String] as? NSNumber)?.intValue, (1...65535).contains(port),
                  // CLI 遇到认不出的代理地址会拒绝启动，所以只放行像主机名或 IP 的
                  !host.isEmpty, host.range(of: "[^A-Za-z0-9.:_-]", options: .regularExpression) == nil
            else { continue }
            return "http://\(host.contains(":") ? "[\(host)]" : host):\(port)"
        }
        return nil
    }
}
