/// A custom step for Workflow Builder, declared under `functions` in the app manifest.
///
/// Declare the step's inputs and outputs as types, and register the step with `Router.onFunction(_:handler:)`:
///
/// ```swift
/// enum CreateTicket: SlackFunction {
///     static let callbackId = "create_ticket"
///
///     struct Inputs: Decodable {
///         let title: String
///         let amount: Int?
///     }
///
///     struct Outputs: Encodable {
///         let ticketId: String
///
///         enum CodingKeys: String, CodingKey {
///             case ticketId = "ticket_id"
///         }
///     }
/// }
/// ```
///
/// The coding keys must match the names of the `input_parameters` and `output_parameters` in the app manifest.
/// Make inputs that are not required optional.
public protocol SlackFunction {
    /// The step's `input_parameters`.
    associatedtype Inputs: Decodable & Sendable
    /// The step's `output_parameters`. It must encode as a JSON object.
    associatedtype Outputs: Encodable & Sendable

    /// The key of the step under `functions` in the app manifest.
    static var callbackId: String { get }
}
