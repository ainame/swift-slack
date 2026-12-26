import Foundation
import OpenAPIRuntime
import SlackClient

/// Identifies the custom step that an interactive request originates from.
struct FunctionExecutionReference {
    let executionId: String?
    let callbackId: String?
}

extension Request {
    /// The step that the request originates from, or `nil` for a request unrelated to a custom step.
    var functionExecution: FunctionExecutionReference? {
        guard case let .interactive(envelope) = self else { return nil }
        return switch envelope.body {
        case let .blockActions(payload):
            payload.functionData.map { .init(executionId: $0.executionId, callbackId: $0.function?.callbackId) }
        case let .blockSuggestion(payload):
            payload.functionData.map { .init(executionId: $0.executionId, callbackId: $0.function?.callbackId) }
        case let .viewSubmission(payload):
            payload.functionData.map { .init(executionId: $0.executionId, callbackId: $0.function?.callbackId) }
        case let .viewClosed(payload):
            payload.functionData.map { .init(executionId: $0.executionId, callbackId: $0.function?.callbackId) }
        case .shortcut, .messageAction, .unsupported:
            nil
        }
    }

    /// The token that Slack issued for the custom step that the request belongs to.
    private var functionToken: String? {
        let token: String? = switch self {
        case let .interactive(envelope):
            switch envelope.body {
            case let .blockActions(payload): payload.botAccessToken
            case let .blockSuggestion(payload): payload.botAccessToken
            case let .viewSubmission(payload): payload.botAccessToken
            case let .viewClosed(payload): payload.botAccessToken
            case .shortcut, .messageAction, .unsupported: nil
            }
        #if Events
        case let .event(envelope):
            if case let .functionExecuted(event) = envelope.event {
                event.botAccessToken
            } else {
                nil
            }
        #endif
        case .slashCommand, .unsupported:
            nil
        }
        return token.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The client for the handler of this request: one that uses the token of its custom step when Slack sent one,
    /// as Bolt does, or else the client of `slack`.
    func client(from slack: Slack) async -> any APIProtocol {
        if let functionToken {
            await slack.makeClient(token: functionToken)
        } else {
            await slack.client
        }
    }
}

#if WebAPI_Functions
extension SlackApp {
    /// A running custom step, for finishing it from an interaction such as a button click or a modal submission.
    ///
    /// Get one with ``SlackApp/Context/function(_:)``. Slack accepts one result for each execution, so a second
    /// call throws.
    public struct FunctionExecution<Outputs: Encodable & Sendable>: Sendable {
        /// The `function_execution_id` of the step.
        public let executionId: String
        let client: any APIProtocol

        /// Completes the step, and passes `outputs` to the following steps of the workflow.
        public func complete(_ outputs: Outputs) async throws {
            try await complete(encoded: OpenAPIObjectContainer(encoding: outputs))
        }

        /// Fails the step. `error` is the message that Slack records for the failure.
        public func fail(error: String) async throws {
            let response = try await client.functionsCompleteError(
                body: .json(.init(functionExecutionId: executionId, error: error)),
            ).ok.body.json
            guard response.ok else {
                throw Slack.Error.genericError("functions.completeError failed: \(response.error ?? "unknown error")")
            }
        }

        func complete(encoded outputs: OpenAPIObjectContainer) async throws {
            let response = try await client.functionsCompleteSuccess(
                body: .json(.init(functionExecutionId: executionId, outputs: outputs)),
            ).ok.body.json
            guard response.ok else {
                throw Slack.Error.genericError("functions.completeSuccess failed: \(response.error ?? "unknown error")")
            }
        }
    }
}

extension SlackApp.Context {
    /// Returns the custom step that this request originates from, to finish it from an interaction.
    ///
    /// Slack links a click on a button that a step posted, and a modal opened from that click, to the step:
    ///
    /// ```swift
    /// router.onViewSubmission("ticket_form") { context, payload in
    ///     try await context.ack()
    ///     let step = try context.function(CreateTicket.self)
    ///     try await step.complete(.init(ticketId: id))
    /// }
    /// ```
    ///
    /// - Throws: An error if the request does not originate from a custom step, or originates from another one.
    public func function<F: SlackFunction>(_: F.Type) throws -> SlackApp.FunctionExecution<F.Outputs> {
        guard let functionExecution, let executionId = functionExecution.executionId else {
            throw Slack.Error.genericError("The request does not originate from a custom step")
        }
        guard functionExecution.callbackId == F.callbackId else {
            throw Slack.Error.genericError(
                "The request originates from the custom step \"\(functionExecution.callbackId ?? "unknown")\", not \"\(F.callbackId)\"",
            )
        }
        return .init(executionId: executionId, client: client)
    }
}

extension OpenAPIObjectContainer {
    /// Throws if `value` does not encode as a JSON object.
    init(encoding value: some Encodable) throws {
        self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(value))
    }
}
#endif
