import Testing
import ZvukMusic
@testable import YAMP

struct NetworkLogTests {
    @Test @MainActor
    func networkErrorsExcludeServerDetails() {
        #expect(LogStore.networkErrorSummary("Invalid token: private-token", statusCode: 401) == "HTTP 401")
        #expect(
            LogStore.networkErrorSummary("GraphQL getProfile returned errors: user@example.com", statusCode: nil)
                == "GraphQL getProfile returned errors"
        )
        let blocked = "Request blocked by Zvuk anti-bot protection (HTTP 418) [x-sp-crid=abc-123]"
        #expect(LogStore.networkErrorSummary(blocked, statusCode: 418) == blocked)
    }

    @Test @MainActor
    func localErrorsExcludeServerDetails() {
        let store = LogStore()
        store.appendLocal(operation: "getProfile", error: ZvukError.unauthorized(message: "private-token"))
        #expect(store.entries.first?.error == AppError.unauthorized.userMessage)
    }

    #if DEBUG
    @Test @MainActor
    func bodyLoggingRequiresOptInAndDisablesOnDetach() {
        let store = LogStore()
        let client = ZvukClient(token: "test")
        store.attach(to: client)
        #expect(!client.logsBodies)

        store.logsBodies = true
        #expect(client.logsBodies)

        store.attach(to: nil)
        #expect(!client.logsBodies)
    }
    #endif
}
