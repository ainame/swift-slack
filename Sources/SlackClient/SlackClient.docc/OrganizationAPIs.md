# SCIM and Audit Logs

Manage the users and groups of an organization, and read its audit events.

## Overview

The [SCIM API](https://docs.slack.dev/reference/scim-api/) and the [Audit Logs API](https://docs.slack.dev/reference/audit-logs-api/) are separate from the Web API. They have their own servers and error formats, and need a user token with a special role instead of the app's bot token. So each has its own client, which you create with that token:

| Client | Scope | Token of | Slack plan | Trait |
| --- | --- | --- | --- | --- |
| ``SCIMClient`` | `admin` | An administrator or owner | Business+ or Enterprise | `SCIMAPI` |
| ``AuditLogsClient`` | `auditlogs:read` | An owner of the Enterprise organization, not an administrator | Enterprise | `AuditLogsAPI` |

### Manage users and groups

``SCIMClient`` supports SCIM 2.0. Slack requires `schemas` in every request with a body. It lists the SCIM schema URNs that a request body uses:

```swift
import OpenAPIAsyncHTTPClient
import SlackClient

let scim = SCIMClient(token: "xoxp-your-admin-token", transport: AsyncHTTPClientTransport())

let created = try await scim.usersCreate(body: .json(.init(
    schemas: [
        "urn:ietf:params:scim:schemas:core:2.0:User",
        "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User",
    ],
    userName: "alice",
    emails: [.init(value: "alice@example.com", primary: true)],
    enterpriseUser: .init(department: "Sales")
)))
```

A failed request does not throw by itself. Read `ok` even if you do not need the response, so that a failure throws. Creation can succeed with `ok` or `created`, and deletion with `ok` or `noContent`.

Change single attributes with a patch. This one deactivates a user:

```swift
_ = try await scim.usersPatch(
    path: .init(id: "U1234567890"),
    body: .json(.init(
        schemas: ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
        operations: [.init(op: .replace, path: "active", value: false)]
    ))
).ok
```

This one adds a member to a group:

```swift
_ = try await scim.groupsPatch(
    path: .init(id: "S1234567890"),
    body: .json(.init(
        schemas: ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
        operations: [
            .init(op: .add, path: "members", value: try .init(unvalidatedValue: [["value": "U1234567890"]])),
        ]
    ))
).ok
```

`usersUpdate` and `groupsUpdate` replace the whole resource, and clear every attribute that you leave out. Do not send back a user that you fetched: ``SCIMUser`` does not have every attribute that Slack supports, such as `primary` of a photo, so the update would clear them. Use a patch instead.

A failed request returns `default` with the HTTP status and a ``SCIMError``. Slack puts the description in `errors` or in `detail`:

```swift
switch try await scim.usersGet(path: .init(id: "U1234567890")) {
case let .ok(response):
    print(try response.body.json.userName ?? "")
case let .default(statusCode, response):
    let error = try response.body.json
    print(statusCode, error.errors?.description ?? error.detail ?? "unknown")
}
```

Slack allows one change to a user or group at a time, and answers others with status 429. `response.headers.retryAfter` then has the seconds to wait. If a failed response has no JSON body, the call throws a `ClientError`, whose `response` has the status.

### Read audit logs

`getLogs` returns events from the newest to the oldest, one page at a time. Pass `nextCursor` to get the next page:

```swift
let auditLogs = AuditLogsClient(token: "xoxp-your-owner-token", transport: AsyncHTTPClientTransport())

var cursor: String?
repeat {
    let page = try await auditLogs.getLogs(
        query: .init(limit: 200, action: ["user_login", "file_downloaded"], cursor: cursor)
    ).ok.body.json
    for entry in page.entries ?? [] {
        print(entry.action ?? "", entry.actor?.user?.email ?? "")
    }
    cursor = page.responseMetadata?.nextCursor
} while cursor?.isEmpty == false
```

The `details` of an event depend on its action. `details.typed` has the known fields, and `details.json` everything that Slack sent, including fields that swift-slack does not know. `typed` is `nil` if a field has an unexpected type:

```swift
let previousAddress = entry.details?.typed?.previousIpAddress
let fields = entry.details?.json?.value as? [String: (any Sendable)?]
let reasons = fields?["ip_address_details"] as? [String]
```

An event's `action` is a string, so actions that swift-slack does not know decode too. `getActions` and `getSchemas` list what Slack can report.

A failed request returns `undocumented` with the HTTP status and the response body, which is empty for some errors.

### Use GovSlack or another server

Both clients take a `serverURL`, for example `https://api.slack-gov.com/scim/v2` for SCIM on GovSlack.

## Topics

- ``SCIMClient``
- ``SCIMAPIProtocol``
- ``AuditLogsClient``
- ``AuditLogsAPIProtocol``
