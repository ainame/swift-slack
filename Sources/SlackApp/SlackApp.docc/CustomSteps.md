# Running Custom Steps for Workflow Builder

Declare a step with typed inputs and outputs, and finish it from its handler or from a later interaction.

## Overview

People add your app's custom steps to their workflows in Workflow Builder. When a workflow reaches one, Slack sends the `function_executed` event, and ``Router/onFunction(_:handler:)`` runs the handler you registered for the step.

Before you start, declare the step under `functions` in the app manifest, and subscribe the app to the `function_executed` event. Handling steps needs the `Events` and `WebAPI_Functions` traits, which are enabled by default.

## Declare and handle a step

Conform a type to ``SlackFunction``. Its `callbackId` is the step's key under `functions` in the app manifest, and the coding keys of `Inputs` and `Outputs` are the names of its `input_parameters` and `output_parameters`. The compiler can't compare them with the manifest, so keep the two in sync.

```swift
import SlackKit

enum CreateTicket: SlackFunction {
    static let callbackId = "create_ticket"

    struct Inputs: Decodable {
        let title: String
        let approver: String

        enum CodingKeys: String, CodingKey {
            case title
            case approver = "approver_id"
        }
    }

    struct Outputs: Encodable {
        let ticketId: String

        enum CodingKeys: String, CodingKey {
            case ticketId = "ticket_id"
        }
    }
}

router.onFunction(CreateTicket.self) { context, inputs in
    guard !inputs.title.isEmpty else {
        return .fail(error: "Enter a title.")
    }
    let id = try await TicketService.create(title: inputs.title)
    return .complete(.init(ticketId: id))
}
```

If the inputs don't decode or the handler throws, swift-slack fails the step with a general message and passes the error to ``Router/onError(_:)``. If the request that reports the result fails, the error also goes to `onError`, and swift-slack doesn't try to report a different result.

## Finish a step from a button or a modal

Return ``SlackApp/SlackApp/FunctionResult/deferred`` when the step waits for a person. Slack links the interactions with a message that the step posted, and with a modal opened from it, to the step. Get the step with ``SlackApp/SlackApp/Context/function(_:)`` in their handlers.

`function_executed` has no `trigger_id`, so the step's handler can't open a modal itself. Post a button first, and open the modal when someone clicks it. The click on a step's button has an interactivity pointer instead of a `trigger_id`, and `views.open` accepts it in the same argument.

```swift
import SlackBlockKitDSL

router.onFunction(CreateTicket.self) { context, inputs in
    let posted = try await context.say(
        text: "Add details for \(inputs.title)",
        channel: inputs.approver,
        blocks: [
            Actions {
                Button("Add details").actionId("open_ticket_form")
            }.render(),
        ]
    )
    // Without the button, nobody could finish the step.
    guard posted else {
        return .fail(error: "The app could not send the request for details.")
    }
    return .deferred
}

router.onAction("open_ticket_form") { context, payload in
    try await context.ack()

    let form = Modal(title: Text("New ticket")) {
        Input("Details") {
            PlainTextInput("details")
        }
        .blockId("details_block")
    }
    .submit(Text("Create"))
    .callbackId("ticket_form")

    let response = try await context.client.viewsOpen(
        body: .json(.init(
            triggerId: payload.triggerId ?? payload.interactivity?.interactivityPointer,
            view: form.asView()
        ))
    ).ok.body.json
    if !response.ok {
        // The button is still there, so the person can click it again.
        context.logger.error("Opening the ticket form failed: \(response.error ?? "unknown error")")
    }
}

router.onViewSubmission("ticket_form") { context, payload in
    try await context.ack()

    let step = try context.function(CreateTicket.self)
    let details = payload.view.state?["details_block", "details"]?.value ?? ""
    let id = try await TicketService.create(title: details)
    try await step.complete(.init(ticketId: id))
}
```

A deferred step stays in progress until your app completes or fails it, so also handle the ways a person can back out, such as a cancel button.

## Tokens

Slack issues a token for each step and for each interaction that belongs to it. In their handlers, `client` and `say` use that token instead of your app's bot token, as Bolt does. Slack revokes the step's token when the step finishes, or after 15 minutes, so use the context of the interaction in its handler rather than one you kept from the step.

## Repeated deliveries

Slack can deliver the same event more than once. In HTTP mode it does so when your app takes longer than three seconds to respond, and swift-slack responds after the handler finishes. ``SlackApp/SlackApp/FunctionContext/executionId`` is the same for each delivery, so record it with the work you do, and skip a step that you have already handled.

## Slack documentation

- [function_executed event](https://docs.slack.dev/reference/events/function_executed)
- [Workflow steps](https://docs.slack.dev/workflows/workflow-steps)
- [functions.completeSuccess](https://docs.slack.dev/reference/methods/functions.completeSuccess)
- [functions.completeError](https://docs.slack.dev/reference/methods/functions.completeError)
- [Tokens](https://docs.slack.dev/authentication/tokens)
