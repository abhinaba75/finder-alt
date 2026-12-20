import Foundation
import AsterCore

let writer = JSONLineWriter()
let server = HelperServer(writer: writer)
server.run()
