# Autotouch Zig SDK

[![CI](https://github.com/Autotouch-AI/autotouch-zig/actions/workflows/ci.yml/badge.svg)](https://github.com/Autotouch-AI/autotouch-zig/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Official Zig SDK for [Autotouch AI](https://www.autotouch.ai).

Autotouch is the outbound harness that puts account research, buying signals, verified emails and mobile numbers, multichannel sequences, a parallel dialer (up to 6 lines at once), and a unified inbox in one workspace—so both AI agents and reps work from the full context, whether you automate outreach or keep rep approval in the loop.

- **Zero external dependencies** — built entirely on the Zig 0.14+ standard library (`std.http`, `std.json`).
- **Full REST API coverage** — auth checks, leads CRUD, scalar-only lead updates, contact channels, companies CRUD, search queries, and canonical bulk deletes.
- **Injectable HTTP transport** — pass a custom `autotouch.Transport` for fast, deterministic offline unit tests with `std.testing.allocator` leak checking.
- **Typed HTTP error classification** — clean error union mapping for `401`, `403`, `404`, `400`/`422`, `429`, and `5xx`.

## Installation

Fetch the package with `zig fetch`:

```bash
zig fetch --save https://github.com/Autotouch-AI/autotouch-zig/archive/refs/tags/v0.1.0.tar.gz
```

Then wire the module in your `build.zig`:

```zig
const autotouch_dep = b.dependency("autotouch", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("autotouch", autotouch_dep.module("autotouch"));
```

## Authentication

Generate a scoped Developer API Key in [Autotouch](https://app.autotouch.ai) (**Settings -> Developer API Keys**). See the [Autotouch REST API documentation](https://www.autotouch.ai/docs/api) for required scopes (`leads:read`, `leads:write`, `companies:read`, `companies:write`).

```bash
export AUTOTOUCH_API_KEY="your-api-key"
```

```zig
const std = @import("std");
const autotouch = @import("autotouch");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var client = try autotouch.Client.initFromEnv(allocator, null);
    defer client.deinit();

    var auth = try client.authCheck();
    defer auth.deinit(allocator);

    std.debug.print("Auth response: {s}\n", .{auth.raw_body});
}
```

## Quickstart

```zig
// Create a lead (POST /leads/)
var lead = try client.createLeadJson(
    "{\"email\":\"alex@acme.com\",\"first_name\":\"Alex\",\"last_name\":\"Rivera\",\"title\":\"VP of Sales\"}",
);
defer lead.deinit(allocator);

// Query leads (POST /leads/query)
var leads = try client.queryLeads(.{
    .search = "Alex",
    .limit = 25,
    .include_count = true,
});
defer leads.deinit(allocator);

// Create a company (POST /companies/)
var company = try client.createCompanyJson(
    "{\"name\":\"Acme Corp\",\"domain\":\"acme.com\",\"employee_count\":250}",
);
defer company.deinit(allocator);
```

## Development

```bash
zig fmt --check .
zig build test
```

## Links

- Website: [https://www.autotouch.ai](https://www.autotouch.ai)
- API Docs: [https://www.autotouch.ai/docs/api](https://www.autotouch.ai/docs/api)
- OpenAPI Spec: [https://github.com/Autotouch-AI/autotouch-openapi](https://github.com/Autotouch-AI/autotouch-openapi)

## License

MIT — see [LICENSE](LICENSE).
