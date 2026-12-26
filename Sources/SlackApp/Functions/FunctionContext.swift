#if Events && WebAPI_Functions
import Foundation
import Logging
import OpenAPIRuntime
import SlackClient

extension SlackApp {
    /// How the handler of a custom step ended.
    public enum FunctionResult<Outputs: Encodable & Sendable>: Sendable {
        /// The step is complete. The workflow continues with the outputs.
        case complete(Outputs)
        /// The step failed. `error` is the message that Slack records for the failure.
        case fail(error: String)
        /// swift-slack reports nothing. The step stays in progress until a later interaction finishes it with
        /// ``SlackApp/Context/function(_:)``. Also return this for a repeated delivery of a step you already handled.
        case deferred
    }

    /// The context of a custom step's handler.
    public struct FunctionContext: Sendable {
        /// The `function_execution_id` of the step. It stays the same when Slack delivers the event again.
        public let executionId: String
        public let event: FunctionExecutedEvent
        public let envelope: EventsApiEnvelope<Event>
        /// A client that uses the token Slack issued for this step, or the app's own client if the event has none.
        ///
        /// Slack revokes the token when the step finishes, or after 15 minutes.
        public let client: any APIProtocol
        public let say: Say
        public let logger: Logger
        /// How many times Slack has retried delivering this event, or `nil` for the first delivery.
        public let retryNum: Int?
        /// Why Slack retried this event, such as `http_timeout`, or `nil` for the first delivery.
        public let retryReason: String?

        init(context: EventContext, envelope: EventsApiEnvelope<Event>, event: FunctionExecutedEvent) throws {
            guard let executionId = event.functionExecutionId else {
                throw Slack.Error.genericError("function_executed has no function_execution_id")
            }
            self.executionId = executionId
            self.event = event
            self.envelope = envelope
            client = context.client
            say = context.say
            logger = context.logger
            retryNum = context.retryNum
            retryReason = context.retryReason
        }

        /// Runs `handler` and reports its result to Slack.
        ///
        /// Reporting is outside the `do` block: a request that failed may still have reached Slack, so a completed
        /// step must not be reported as failed as well.
        func run<Inputs: Decodable & Sendable, Outputs>(
            _ handler: @Sendable (FunctionContext, Inputs) async throws -> FunctionResult<Outputs>,
        ) async throws {
            let execution = FunctionExecution<Outputs>(executionId: executionId, client: client)
            let result: FunctionResult<OpenAPIObjectContainer>
            do {
                let inputs = try JSONDecoder().decode(
                    Inputs.self,
                    from: JSONEncoder().encode(event.inputs?.additionalProperties ?? .init()),
                )
                let returned = try await handler(self, inputs)
                // A cancelled handler can return normally. Its result may describe the interruption, not the step.
                try Task.checkCancellation()
                result = switch returned {
                case let .complete(outputs): try .complete(.init(encoding: outputs))
                case let .fail(error): .fail(error: error)
                case .deferred: .deferred
                }
            } catch {
                if !Task.isCancelled {
                    do {
                        try await execution.fail(error: "The app could not complete this step.")
                    } catch {
                        // Log only the type: a `ClientError` describes the whole request.
                        logger.error("Failing the custom step \(executionId) failed: \(type(of: error))")
                    }
                }
                throw error
            }

            switch result {
            case let .complete(outputs): try await execution.complete(encoded: outputs)
            case let .fail(error): try await execution.fail(error: error)
            case .deferred: break
            }
        }
    }
}
#endif
