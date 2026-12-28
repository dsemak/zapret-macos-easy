// Checks that the system curl cannot do.
//   net-probe page URL         full page over TCP with a browser-sized TLS hello (two packets)
//   net-probe quic HOST        QUIC handshake (h3) over IPv4, no fallback to TCP
//   net-probe stun HOST PORT   STUN request, the same kind of packet Discord voice starts with
// Exit code 0 when the server answered.
import Foundation
import Network

func finish(_ ok: Bool) -> Never { exit(ok ? 0 : 1) }

func ipv4(_ parameters: NWParameters) -> NWParameters {
  if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
    ip.version = .v4
  }
  return parameters
}

let args = CommandLine.arguments
guard args.count >= 3 else {
  FileHandle.standardError.write(Data("usage: net-probe page URL | quic HOST | stun HOST PORT\n".utf8))
  exit(2)
}
if args[1] == "page" {
  guard let url = URL(string: args[2]) else { exit(2) }
  let config = URLSessionConfiguration.ephemeral
  config.connectionProxyDictionary = [:]
  config.timeoutIntervalForResource = 4
  var request = URLRequest(url: url)
  request.assumesHTTP3Capable = false
  // The completion handler runs only after the whole body has arrived
  URLSession(configuration: config).dataTask(with: request) { _, response, error in
    finish(error == nil && response != nil)
  }.resume()
  dispatchMain()
}

let host = NWEndpoint.Host(args[2])
let connection: NWConnection

switch args[1] {
case "quic":
  connection = NWConnection(
    host: host, port: 443, using: ipv4(NWParameters(quic: NWProtocolQUIC.Options(alpn: ["h3"]))))
  connection.stateUpdateHandler = { state in
    switch state {
    case .ready: finish(true)
    case .failed, .waiting: finish(false)
    default: break
    }
  }
case "stun":
  guard args.count == 4, let port = NWEndpoint.Port(args[3]) else { exit(2) }
  // Binding request: type, length, magic cookie, transaction id
  let id = Data((0..<12).map { _ in UInt8.random(in: 0...255) })
  let request = Data([0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42]) + id
  connection = NWConnection(host: host, port: port, using: ipv4(.udp))
  connection.stateUpdateHandler = { state in
    switch state {
    case .ready:
      connection.receiveMessage { data, _, _, _ in
        guard let data, data.count >= 20 else { finish(false) }
        finish(data[0] == 0x01 && data[1] == 0x01 && data[8..<20].elementsEqual(id))
      }
      // UDP loses packets, so repeat
      for delay in [0.0, 0.5, 1.5] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
          connection.send(content: request, completion: .idempotent)
        }
      }
    case .failed, .waiting: finish(false)
    default: break
    }
  }
default: exit(2)
}
connection.start(queue: .main)
DispatchQueue.main.asyncAfter(deadline: .now() + 4) { finish(false) }
dispatchMain()
