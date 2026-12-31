# SCIM and Audit Logs

Manage the users and groups of an organization, and read its audit events.

## Overview

The [SCIM API](https://docs.slack.dev/reference/scim-api/) and the [Audit Logs API](https://docs.slack.dev/reference/audit-logs-api/) are separate from the Web API. They have their own servers and error formats, and need a user token of an administrator or owner instead of the app's bot token. So each has its own client, which you create with that token:

| Client | Scope | Slack plan | Trait |
| --- | --- | --- | --- |
| ``SCIMClient`` | `admin` | Business+ or Enterprise | `SCIMAPI` |
| ``AuditLogsClient`` | `auditlogs:read` | Enterprise | `AuditLogsAPI` |

### Manage users and groups

``SCIMClient`` supports SCIM 2.0. `schemas` lists the SCIM schema URNs that a request body uses:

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

Change single attributes with a patch. This one deactivates a user:

```swift
_ = try await scim.usersPatch(
    path: .init(id: "U1234567890"),
    body: .json(.init(
        schemas: ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
        operations: [.init(op: .replace, path: "active", value: false)]
    ))
)
```

`usersUpdate` and `groupsUpdate` replace the whole resource, and clear every attribute that you leave out.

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

An event's `action` is a string, so actions that swift-slack does not know decode too. `getActions` and `getSchemas` list what Slack can report.

A failed request returns `undocumented` with the HTTP status and the response body, which is empty for some errors.

### Use GovSlack or another server

Both clients take a `serverURL`, for example `https://api.slack-gov.com/scim/v2` for SCIM on GovSlack.

## Topics

- ``SCIMClient``
- ``SCIMAPIProtocol``
- ``AuditLogsClient``
- ``AuditLogsAPIProtocol``
