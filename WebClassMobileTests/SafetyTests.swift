import Foundation
import Testing
@testable import WebClassMobile

struct SafetyTests {
    @Test func acceptsOnlyEncryptedAddresses() {
        #expect(School.webClassRoot("lms.example.com/webclass/login.php?x=1")?.absoluteString == "https://lms.example.com/webclass/")
        for bad in ["http://lms.example.com", "https://user@lms.example.com", "https://user:pass@lms.example.com", "javascript:alert(1)", "file:///etc", "lms", ""] {
            #expect(School.webClassRoot(bad) == nil, "\(bad)")
        }
    }

    @Test func fileNamesStayInsideTheFolder() {
        #expect("../../a.pdf".safeFileName == "..-..-a.pdf")
        #expect("..".safeFileName == "file" && "".safeFileName == "file" && !"a/b\\c:d\n.pdf".safeFileName.contains(/[\/\\:\n]/))
        let long = String(repeating: "あ", count: 300) + ".pdf"
        #expect(long.safeFileName.utf8.count < 255 && long.safeFileName.hasSuffix(".pdf"))
    }

    @Test func opensOnlyKnownKindsOfLinks() throws {
        for (link, isSafe) in ["https://example.com": true, "MAILTO:a@example.com": true, "shortcuts://run-shortcut?name=x": false, "javascript:alert(1)": false, "file:///a": false] {
            #expect(try #require(URL(string: link)).isSafeLink == isSafe, "\(link)")
        }
    }
}
