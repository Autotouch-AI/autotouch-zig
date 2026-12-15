//! Official Zig SDK for the Autotouch AI REST API (https://www.autotouch.ai).
//!
//! Built entirely on the Zig standard library (`std.http`, `std.json`) with
//! zero external dependencies. Supports authentication checks, lead management,
//! company management, structured HTTP error classification, and injectable
//! HTTP transports for deterministic offline unit tests.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const sdk_version = "0.1.0";
pub const default_base_url = "https://app.autotouch.ai/api";
pub const default_user_agent = "autotouch-zig/" ++ sdk_version;
pub const env_api_key = "AUTOTOUCH_API_KEY";
pub const env_base_url = "AUTOTOUCH_BASE_URL";

const lead_contact_channel_keys = [_][]const u8{
    "email",
    "email_addresses",
    "phone",
    "phone_number",
    "primary_phone",
    "phone_numbers",
};

pub const Error = error{
    MissingApiKey,
    InvalidBaseUrl,
    InvalidUserAgent,
    EmptyIdentifier,
    EmptySelection,
    EmptyContactChannels,
    InvalidLimit,
    InvalidPayload,
    Unauthorized,
    Forbidden,
    NotFound,
    ValidationFailed,
    RateLimited,
    ServerError,
    ApiError,
};

pub const Request = struct {
    method: std.http.Method,
    url: []const u8,
    headers: []const std.http.Header,
    body: ?[]const u8 = null,
};

pub const Response = struct {
    status_code: u16,
    body: []u8,

    pub fn deinit(self: *Response, allocator: Allocator) void {
        allocator.free(self.body);
    }
};

pub const Transport = struct {
    context: *anyopaque,
    sendFn: *const fn (context: *anyopaque, allocator: Allocator, req: Request) anyerror!Response,

    pub fn send(self: Transport, allocator: Allocator, req: Request) anyerror!Response {
        return self.sendFn(self.context, allocator, req);
    }
};

pub const ApiResult = struct {
    status_code: u16,
    raw_body: []u8,
    parsed: ?std.json.Parsed(std.json.Value) = null,

    pub fn deinit(self: *ApiResult, allocator: Allocator) void {
        if (self.parsed) |*p| {
            p.deinit();
        }
        allocator.free(self.raw_body);
    }

    pub fn value(self: *const ApiResult) ?std.json.Value {
        if (self.parsed) |p| return p.value;
        return null;
    }
};

pub const Options = struct {
    api_key: []const u8,
    base_url: []const u8 = default_base_url,
    user_agent: []const u8 = default_user_agent,
    transport: ?Transport = null,
};

pub const QueryLeadsOptions = struct {
    search: ?[]const u8 = null,
    limit: u32 = 25,
    cursor: ?[]const u8 = null,
    include_count: ?bool = null,
    include_research_data: ?bool = null,
    visible_columns: ?[]const []const u8 = null,
};

pub const QueryCompaniesOptions = struct {
    search: ?[]const u8 = null,
    qualified_only: bool = false,
    sort: ?[]const u8 = null,
    order: ?[]const u8 = null,
    limit: u32 = 25,
    offset: ?u32 = null,
    cursor: ?[]const u8 = null,
    include_memory: ?bool = null,
    columns: ?[]const []const u8 = null,
};

pub const ContactChannelsInput = struct {
    emails: []const []const u8 = &.{},
    phones: []const []const u8 = &.{},
};

pub const Client = struct {
    allocator: Allocator,
    api_key: []u8,
    base_url: []u8,
    user_agent: []u8,
    transport: ?Transport,

    /// Initializes a new Autotouch API client. Call `deinit()` when finished.
    pub fn init(allocator: Allocator, options: Options) !Client {
        const clean_key = std.mem.trim(u8, options.api_key, " \t\r\n");
        if (clean_key.len == 0) return Error.MissingApiKey;

        const clean_base = std.mem.trimRight(u8, std.mem.trim(u8, options.base_url, " \t\r\n"), "/");
        if (clean_base.len == 0) return Error.InvalidBaseUrl;

        const clean_agent = std.mem.trim(u8, options.user_agent, " \t\r\n");
        if (clean_agent.len == 0) return Error.InvalidUserAgent;

        const key_copy = try allocator.dupe(u8, clean_key);
        errdefer allocator.free(key_copy);

        const base_copy = try allocator.dupe(u8, clean_base);
        errdefer allocator.free(base_copy);

        const agent_copy = try allocator.dupe(u8, clean_agent);
        errdefer allocator.free(agent_copy);

        return .{
            .allocator = allocator,
            .api_key = key_copy,
            .base_url = base_copy,
            .user_agent = agent_copy,
            .transport = options.transport,
        };
    }

    /// Initializes a client from `AUTOTOUCH_API_KEY` and optional `AUTOTOUCH_BASE_URL`.
    pub fn initFromEnv(allocator: Allocator, transport: ?Transport) !Client {
        const api_key = std.process.getEnvVarOwned(allocator, env_api_key) catch return Error.MissingApiKey;
        defer allocator.free(api_key);

        const base_url = std.process.getEnvVarOwned(allocator, env_base_url) catch null;
        defer if (base_url) |b| allocator.free(b);

        return init(allocator, .{
            .api_key = api_key,
            .base_url = base_url orelse default_base_url,
            .transport = transport,
        });
    }

    pub fn deinit(self: *Client) void {
        self.allocator.free(self.api_key);
        self.allocator.free(self.base_url);
        self.allocator.free(self.user_agent);
    }

    /// Formats client metadata without leaking the API key.
    pub fn format(
        self: Client,
        comptime _: []const u8,
        _: std.fmt.FormatOptions,
        writer: anytype,
    ) !void {
        try writer.print("AutotouchClient(base_url=\"{s}\")", .{self.base_url});
    }

    /// Verifies the configured Developer API Key via `GET /auth/check`.
    pub fn authCheck(self: *const Client) !ApiResult {
        return self.request(.GET, "/auth/check", null);
    }

    /// Creates a lead via `POST /leads/` from a JSON object string.
    pub fn createLeadJson(self: *const Client, payload_json: []const u8) !ApiResult {
        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, payload_json, .{}) catch return Error.InvalidPayload;
        defer parsed.deinit();
        if (parsed.value != .object) return Error.InvalidPayload;

        return self.request(.POST, "/leads/", payload_json);
    }

    /// Retrieves a lead by ID via `GET /leads/{id}`.
    pub fn getLead(self: *const Client, lead_id: []const u8) !ApiResult {
        const path = try self.buildIdPath("/leads/", lead_id, "");
        defer self.allocator.free(path);
        return self.request(.GET, path, null);
    }

    /// Updates scalar profile fields on an existing lead via `PUT /leads/{id}`.
    /// Contact channel fields and nested objects/arrays are automatically stripped.
    pub fn updateLeadJson(self: *const Client, lead_id: []const u8, payload_json: []const u8) !ApiResult {
        const path = try self.buildIdPath("/leads/", lead_id, "");
        defer self.allocator.free(path);

        var parsed = std.json.parseFromSlice(std.json.Value, self.allocator, payload_json, .{}) catch return Error.InvalidPayload;
        defer parsed.deinit();
        if (parsed.value != .object) return Error.InvalidPayload;

        var filtered = std.json.ObjectMap.init(self.allocator);
        defer filtered.deinit();

        var it = parsed.value.object.iterator();
        while (it.next()) |entry| {
            const key = entry.key_ptr.*;
            const val = entry.value_ptr.*;
            if (isContactChannelKey(key)) continue;
            if (val == .object or val == .array) continue;
            try filtered.put(key, val);
        }

        const encoded = try stringifyValue(self.allocator, .{ .object = filtered });
        defer self.allocator.free(encoded);

        return self.request(.PUT, path, encoded);
    }

    /// Merges additional emails and/or phone numbers onto a lead via
    /// `POST /leads/{id}/contact-channels`.
    pub fn addLeadContactChannels(
        self: *const Client,
        lead_id: []const u8,
        input: ContactChannelsInput,
    ) !ApiResult {
        const path = try self.buildIdPath("/leads/", lead_id, "/contact-channels");
        defer self.allocator.free(path);

        var emails = std.ArrayList(std.json.Value).init(self.allocator);
        defer emails.deinit();
        for (input.emails) |raw| {
            const trimmed = std.mem.trim(u8, raw, " \t\r\n");
            if (trimmed.len > 0) try emails.append(.{ .string = trimmed });
        }

        var phones = std.ArrayList(std.json.Value).init(self.allocator);
        defer phones.deinit();
        for (input.phones) |raw| {
            const trimmed = std.mem.trim(u8, raw, " \t\r\n");
            if (trimmed.len > 0) try phones.append(.{ .string = trimmed });
        }

        if (emails.items.len == 0 and phones.items.len == 0) {
            return Error.EmptyContactChannels;
        }

        var obj = std.json.ObjectMap.init(self.allocator);
        defer obj.deinit();
        if (emails.items.len > 0) try obj.put("emails", .{ .array = emails });
        if (phones.items.len > 0) try obj.put("phones", .{ .array = phones });

        const encoded = try stringifyValue(self.allocator, .{ .object = obj });
        defer self.allocator.free(encoded);

        return self.request(.POST, path, encoded);
    }

    /// Searches and paginates leads via `POST /leads/query`.
    pub fn queryLeads(self: *const Client, options: QueryLeadsOptions) !ApiResult {
        if (options.limit == 0) return Error.InvalidLimit;

        var pagination = std.json.ObjectMap.init(self.allocator);
        defer pagination.deinit();
        try pagination.put("limit", .{ .integer = @intCast(options.limit) });
        if (options.cursor) |cursor| {
            const clean = std.mem.trim(u8, cursor, " \t\r\n");
            if (clean.len > 0) try pagination.put("cursor", .{ .string = clean });
        }

        var body = std.json.ObjectMap.init(self.allocator);
        defer body.deinit();
        try body.put("pagination", .{ .object = pagination });

        if (options.search) |search| {
            const clean = std.mem.trim(u8, search, " \t\r\n");
            if (clean.len > 0) try body.put("search", .{ .string = clean });
        }
        if (options.include_count) |v| try body.put("include_count", .{ .bool = v });
        if (options.include_research_data) |v| try body.put("include_research_data", .{ .bool = v });

        var cols = std.ArrayList(std.json.Value).init(self.allocator);
        defer cols.deinit();
        if (options.visible_columns) |columns| {
            for (columns) |col| {
                const clean = std.mem.trim(u8, col, " \t\r\n");
                if (clean.len > 0) try cols.append(.{ .string = clean });
            }
            if (cols.items.len > 0) try body.put("visible_columns", .{ .array = cols });
        }

        const encoded = try stringifyValue(self.allocator, .{ .object = body });
        defer self.allocator.free(encoded);

        return self.request(.POST, "/leads/query", encoded);
    }

    /// Deletes one or more leads by ID via `POST /leads/delete`.
    pub fn deleteLeads(self: *const Client, lead_ids: []const []const u8) !ApiResult {
        const encoded = try buildDeleteSelectionJson(self.allocator, lead_ids);
        defer self.allocator.free(encoded);
        return self.request(.POST, "/leads/delete", encoded);
    }

    /// Creates a company via `POST /companies/`.
    /// Numeric `employee_count` fields are coerced to JSON strings as required by the API.
    pub fn createCompanyJson(self: *const Client, payload_json: []const u8) !ApiResult {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();

        const parsed = std.json.parseFromSlice(std.json.Value, a, payload_json, .{}) catch return Error.InvalidPayload;
        if (parsed.value != .object) return Error.InvalidPayload;

        const normalized = try normalizeCompanyObject(a, parsed.value.object, false);
        const encoded = try stringifyValue(self.allocator, .{ .object = normalized });
        defer self.allocator.free(encoded);

        return self.request(.POST, "/companies/", encoded);
    }

    /// Retrieves a company by ID via `GET /companies/{id}`.
    pub fn getCompany(self: *const Client, company_id: []const u8) !ApiResult {
        const path = try self.buildIdPath("/companies/", company_id, "");
        defer self.allocator.free(path);
        return self.request(.GET, path, null);
    }

    /// Updates mutable company fields via `PATCH /companies/{id}`.
    /// Omits `domain` (immutable on update) and coerces `employee_count` to a string.
    pub fn updateCompanyJson(
        self: *const Client,
        company_id: []const u8,
        payload_json: []const u8,
    ) !ApiResult {
        const path = try self.buildIdPath("/companies/", company_id, "");
        defer self.allocator.free(path);

        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();

        const parsed = std.json.parseFromSlice(std.json.Value, a, payload_json, .{}) catch return Error.InvalidPayload;
        if (parsed.value != .object) return Error.InvalidPayload;

        const normalized = try normalizeCompanyObject(a, parsed.value.object, true);
        const encoded = try stringifyValue(self.allocator, .{ .object = normalized });
        defer self.allocator.free(encoded);

        return self.request(.PATCH, path, encoded);
    }

    /// Searches and paginates companies via `POST /companies/query`.
    pub fn queryCompanies(self: *const Client, options: QueryCompaniesOptions) !ApiResult {
        if (options.limit == 0) return Error.InvalidLimit;

        var body = std.json.ObjectMap.init(self.allocator);
        defer body.deinit();
        try body.put("qualified_only", .{ .bool = options.qualified_only });
        try body.put("limit", .{ .integer = @intCast(options.limit) });

        if (options.search) |search| {
            const clean = std.mem.trim(u8, search, " \t\r\n");
            if (clean.len > 0) try body.put("search", .{ .string = clean });
        }
        if (options.sort) |sort| {
            const clean = std.mem.trim(u8, sort, " \t\r\n");
            if (clean.len > 0) try body.put("sort", .{ .string = clean });
        }
        if (options.order) |order| {
            const clean = std.mem.trim(u8, order, " \t\r\n");
            if (clean.len > 0) try body.put("order", .{ .string = clean });
        }
        if (options.offset) |offset| try body.put("offset", .{ .integer = @intCast(offset) });
        if (options.cursor) |cursor| {
            const clean = std.mem.trim(u8, cursor, " \t\r\n");
            if (clean.len > 0) try body.put("cursor", .{ .string = clean });
        }
        if (options.include_memory) |v| try body.put("include_memory", .{ .bool = v });

        var cols = std.ArrayList(std.json.Value).init(self.allocator);
        defer cols.deinit();
        if (options.columns) |columns| {
            for (columns) |col| {
                const clean = std.mem.trim(u8, col, " \t\r\n");
                if (clean.len > 0) try cols.append(.{ .string = clean });
            }
            if (cols.items.len > 0) try body.put("columns", .{ .array = cols });
        }

        const encoded = try stringifyValue(self.allocator, .{ .object = body });
        defer self.allocator.free(encoded);

        return self.request(.POST, "/companies/query", encoded);
    }

    /// Deletes one or more companies by ID via `POST /companies/delete`.
    pub fn deleteCompanies(self: *const Client, company_ids: []const []const u8) !ApiResult {
        const encoded = try buildDeleteSelectionJson(self.allocator, company_ids);
        defer self.allocator.free(encoded);
        return self.request(.POST, "/companies/delete", encoded);
    }

    /// Sends an authenticated JSON HTTP request.
    pub fn request(
        self: *const Client,
        method: std.http.Method,
        path: []const u8,
        body: ?[]const u8,
    ) !ApiResult {
        const auth_header = try std.fmt.allocPrint(self.allocator, "Bearer {s}", .{self.api_key});
        defer self.allocator.free(auth_header);

        const url = if (path.len > 0 and path[0] == '/')
            try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ self.base_url, path })
        else
            try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.base_url, path });
        defer self.allocator.free(url);

        var headers_buf: [4]std.http.Header = undefined;
        headers_buf[0] = .{ .name = "Authorization", .value = auth_header };
        headers_buf[1] = .{ .name = "Accept", .value = "application/json" };
        headers_buf[2] = .{ .name = "User-Agent", .value = self.user_agent };
        var header_len: usize = 3;
        if (body != null) {
            headers_buf[3] = .{ .name = "Content-Type", .value = "application/json" };
            header_len = 4;
        }

        const req = Request{
            .method = method,
            .url = url,
            .headers = headers_buf[0..header_len],
            .body = body,
        };

        var resp = if (self.transport) |t|
            try t.send(self.allocator, req)
        else
            try sendWithStdHttp(self.allocator, req);

        if (resp.status_code < 200 or resp.status_code >= 300) {
            defer resp.deinit(self.allocator);
            return classifyHttpStatus(resp.status_code);
        }

        var parsed: ?std.json.Parsed(std.json.Value) = null;
        if (std.mem.trim(u8, resp.body, " \t\r\n").len > 0) {
            parsed = std.json.parseFromSlice(std.json.Value, self.allocator, resp.body, .{}) catch null;
        }

        return .{
            .status_code = resp.status_code,
            .raw_body = resp.body,
            .parsed = parsed,
        };
    }

    fn buildIdPath(
        self: *const Client,
        prefix: []const u8,
        raw_id: []const u8,
        suffix: []const u8,
    ) ![]u8 {
        const clean = std.mem.trim(u8, raw_id, " \t\r\n");
        if (clean.len == 0) return Error.EmptyIdentifier;

        const encoded = try percentEncodeSegment(self.allocator, clean);
        defer self.allocator.free(encoded);

        return std.fmt.allocPrint(self.allocator, "{s}{s}{s}", .{ prefix, encoded, suffix });
    }
};

/// Extracts the primary email from a parsed lead JSON object.
pub fn primaryEmail(lead: std.json.Value) ?[]const u8 {
    if (lead != .object) return null;
    if (lead.object.get("email")) |direct| {
        if (direct == .string) {
            const trimmed = std.mem.trim(u8, direct.string, " \t\r\n");
            if (trimmed.len > 0) return trimmed;
        }
    }

    if (lead.object.get("email_addresses")) |list| {
        if (list == .array) {
            var first: ?[]const u8 = null;
            for (list.array.items) |entry| {
                var addr: ?[]const u8 = null;
                var is_primary = false;
                switch (entry) {
                    .string => |s| addr = std.mem.trim(u8, s, " \t\r\n"),
                    .object => |obj| {
                        if (obj.get("address")) |a| {
                            if (a == .string) addr = std.mem.trim(u8, a.string, " \t\r\n");
                        } else if (obj.get("email")) |e| {
                            if (e == .string) addr = std.mem.trim(u8, e.string, " \t\r\n");
                        }
                        if (obj.get("is_primary")) |p| {
                            if (p == .bool) is_primary = p.bool;
                        } else if (obj.get("primary")) |p| {
                            if (p == .bool) is_primary = p.bool;
                        }
                    },
                    else => {},
                }
                if (addr) |a| {
                    if (a.len > 0) {
                        if (is_primary) return a;
                        if (first == null) first = a;
                    }
                }
            }
            return first;
        }
    }
    return null;
}

/// Maps a non-2xx HTTP status code to a typed Autotouch error.
pub fn classifyHttpStatus(status_code: u16) Error {
    return switch (status_code) {
        401 => Error.Unauthorized,
        403 => Error.Forbidden,
        404 => Error.NotFound,
        400, 422 => Error.ValidationFailed,
        429 => Error.RateLimited,
        500...599 => Error.ServerError,
        else => Error.ApiError,
    };
}

fn isContactChannelKey(key: []const u8) bool {
    for (lead_contact_channel_keys) |k| {
        if (std.mem.eql(u8, key, k)) return true;
    }
    return false;
}

fn normalizeCompanyObject(
    allocator: Allocator,
    src: std.json.ObjectMap,
    omit_domain: bool,
) !std.json.ObjectMap {
    var out = std.json.ObjectMap.init(allocator);
    var it = src.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        const val = entry.value_ptr.*;
        if (omit_domain and std.mem.eql(u8, key, "domain")) continue;
        if (std.mem.eql(u8, key, "employee_count")) {
            switch (val) {
                .integer => |n| {
                    const s = try std.fmt.allocPrint(allocator, "{d}", .{n});
                    try out.put(key, .{ .string = s });
                    continue;
                },
                .float => |f| {
                    const s = try std.fmt.allocPrint(allocator, "{d}", .{f});
                    try out.put(key, .{ .string = s });
                    continue;
                },
                else => {},
            }
        }
        try out.put(key, val);
    }
    return out;
}

fn buildDeleteSelectionJson(allocator: Allocator, ids: []const []const u8) ![]u8 {
    var clean_ids = std.ArrayList(std.json.Value).init(allocator);
    defer clean_ids.deinit();

    for (ids) |raw| {
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len > 0) try clean_ids.append(.{ .string = trimmed });
    }
    if (clean_ids.items.len == 0) return Error.EmptySelection;

    var selection = std.json.ObjectMap.init(allocator);
    defer selection.deinit();
    try selection.put("mode", .{ .string = "ids" });
    try selection.put("ids", .{ .array = clean_ids });

    var root = std.json.ObjectMap.init(allocator);
    defer root.deinit();
    try root.put("selection", .{ .object = selection });

    return stringifyValue(allocator, .{ .object = root });
}

fn stringifyValue(allocator: Allocator, val: std.json.Value) ![]u8 {
    var out = std.ArrayList(u8).init(allocator);
    errdefer out.deinit();
    try std.json.stringify(val, .{}, out.writer());
    return out.toOwnedSlice();
}

fn percentEncodeSegment(allocator: Allocator, input: []const u8) ![]u8 {
    var out = std.ArrayList(u8).init(allocator);
    errdefer out.deinit();
    for (input) |c| {
        const unreserved = std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.' or c == '~';
        if (unreserved) {
            try out.append(c);
        } else {
            try out.writer().print("%{X:0>2}", .{c});
        }
    }
    return out.toOwnedSlice();
}

fn sendWithStdHttp(allocator: Allocator, req: Request) !Response {
    var http_client = std.http.Client{ .allocator = allocator };
    defer http_client.deinit();

    var response_body = std.ArrayList(u8).init(allocator);
    errdefer response_body.deinit();

    const result = try http_client.fetch(.{
        .location = .{ .url = req.url },
        .method = req.method,
        .payload = req.body,
        .extra_headers = req.headers,
        .response_storage = .{ .dynamic = &response_body },
    });

    return .{
        .status_code = @intFromEnum(result.status),
        .body = try response_body.toOwnedSlice(),
    };
}

// ---------------------------------------------------------------------------
// Unit tests
// ---------------------------------------------------------------------------

const MockTransport = struct {
    status_code: u16 = 200,
    response_body: []const u8 = "{\"ok\":true}",
    last_method: ?std.http.Method = null,
    last_url: ?[]u8 = null,
    last_auth: ?[]u8 = null,
    last_user_agent: ?[]u8 = null,
    last_body: ?[]u8 = null,
    allocator: Allocator,

    fn deinit(self: *MockTransport) void {
        if (self.last_url) |u| self.allocator.free(u);
        if (self.last_auth) |a| self.allocator.free(a);
        if (self.last_user_agent) |ua| self.allocator.free(ua);
        if (self.last_body) |b| self.allocator.free(b);
    }

    fn transport(self: *MockTransport) Transport {
        return .{
            .context = self,
            .sendFn = send,
        };
    }

    fn send(ctx: *anyopaque, allocator: Allocator, req: Request) anyerror!Response {
        const self: *MockTransport = @ptrCast(@alignCast(ctx));
        if (self.last_url) |u| self.allocator.free(u);
        if (self.last_auth) |a| self.allocator.free(a);
        if (self.last_user_agent) |ua| self.allocator.free(ua);
        if (self.last_body) |b| self.allocator.free(b);

        self.last_method = req.method;
        self.last_url = try self.allocator.dupe(u8, req.url);
        self.last_auth = null;
        self.last_user_agent = null;
        for (req.headers) |h| {
            if (std.mem.eql(u8, h.name, "Authorization")) {
                self.last_auth = try self.allocator.dupe(u8, h.value);
            } else if (std.mem.eql(u8, h.name, "User-Agent")) {
                self.last_user_agent = try self.allocator.dupe(u8, h.value);
            }
        }
        self.last_body = if (req.body) |b| try self.allocator.dupe(u8, b) else null;

        return .{
            .status_code = self.status_code,
            .body = try allocator.dupe(u8, self.response_body),
        };
    }
};

test "client configuration validation and redaction" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(Error.MissingApiKey, Client.init(allocator, .{ .api_key = "   " }));
    try std.testing.expectError(Error.InvalidBaseUrl, Client.init(allocator, .{ .api_key = "k", .base_url = "///" }));
    try std.testing.expectError(Error.InvalidUserAgent, Client.init(allocator, .{ .api_key = "k", .user_agent = " " }));

    var client = try Client.init(allocator, .{
        .api_key = "at_secret_value",
        .base_url = "https://app.autotouch.ai/api/",
    });
    defer client.deinit();

    try std.testing.expectEqualStrings("https://app.autotouch.ai/api", client.base_url);
    const formatted = try std.fmt.allocPrint(allocator, "{any}", .{client});
    defer allocator.free(formatted);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "at_secret_value") == null);
    try std.testing.expect(std.mem.indexOf(u8, formatted, "https://app.autotouch.ai/api") != null);
}

test "authCheck sends bearer token and parses JSON" {
    const allocator = std.testing.allocator;
    var mock = MockTransport{
        .allocator = allocator,
        .response_body = "{\"authenticated\":true}",
    };
    defer mock.deinit();

    var client = try Client.init(allocator, .{
        .api_key = "at_test_key",
        .transport = mock.transport(),
    });
    defer client.deinit();

    var res = try client.authCheck();
    defer res.deinit(allocator);

    try std.testing.expectEqual(std.http.Method.GET, mock.last_method.?);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/auth/check", mock.last_url.?);
    try std.testing.expectEqualStrings("Bearer at_test_key", mock.last_auth.?);
    try std.testing.expectEqualStrings(default_user_agent, mock.last_user_agent.?);
    try std.testing.expect(res.value().?.object.get("authenticated").?.bool);
}

test "leads CRUD, scalar filtering, contact channels, query, and delete" {
    const allocator = std.testing.allocator;
    var mock = MockTransport{
        .allocator = allocator,
        .response_body = "{\"id\":\"lead_123\"}",
    };
    defer mock.deinit();

    var client = try Client.init(allocator, .{
        .api_key = "at_test_key",
        .transport = mock.transport(),
    });
    defer client.deinit();

    var created = try client.createLeadJson("{\"email\":\"alex@acme.com\",\"first_name\":\"Alex\"}");
    defer created.deinit(allocator);
    try std.testing.expectEqual(std.http.Method.POST, mock.last_method.?);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/leads/", mock.last_url.?);

    var fetched = try client.getLead("lead/123");
    defer fetched.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/leads/lead%2F123", mock.last_url.?);

    var updated = try client.updateLeadJson(
        "lead_123",
        "{\"title\":\"VP Sales\",\"email\":\"skip@acme.com\",\"phone\":\"+1555\",\"meta\":{\"a\":1}}",
    );
    defer updated.deinit(allocator);
    try std.testing.expectEqual(std.http.Method.PUT, mock.last_method.?);
    var parsed_update = try std.json.parseFromSlice(std.json.Value, allocator, mock.last_body.?, .{});
    defer parsed_update.deinit();
    try std.testing.expectEqual(@as(usize, 1), parsed_update.value.object.count());
    try std.testing.expectEqualStrings("VP Sales", parsed_update.value.object.get("title").?.string);

    var channels = try client.addLeadContactChannels("lead_123", .{
        .emails = &.{ "alex@acme.com", " " },
        .phones = &.{"+15551234567"},
    });
    defer channels.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/leads/lead_123/contact-channels", mock.last_url.?);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "\"emails\":[\"alex@acme.com\"]") != null);

    var queried = try client.queryLeads(.{
        .search = "Alex",
        .limit = 10,
        .cursor = "cur_1",
        .include_count = true,
    });
    defer queried.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/leads/query", mock.last_url.?);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "\"limit\":10") != null);

    var deleted = try client.deleteLeads(&.{ "lead_1", " ", "lead_2" });
    defer deleted.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/leads/delete", mock.last_url.?);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "\"mode\":\"ids\"") != null);
}

test "companies create and update coerce employee_count and omit immutable domain" {
    const allocator = std.testing.allocator;
    var mock = MockTransport{
        .allocator = allocator,
        .response_body = "{\"id\":\"comp_1\"}",
    };
    defer mock.deinit();

    var client = try Client.init(allocator, .{
        .api_key = "at_test_key",
        .transport = mock.transport(),
    });
    defer client.deinit();

    var created = try client.createCompanyJson("{\"name\":\"Acme\",\"domain\":\"acme.com\",\"employee_count\":250}");
    defer created.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/companies/", mock.last_url.?);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "\"employee_count\":\"250\"") != null);

    var updated = try client.updateCompanyJson("comp_1", "{\"name\":\"Acme Inc\",\"domain\":\"new.com\",\"employee_count\":500}");
    defer updated.deinit(allocator);
    try std.testing.expectEqual(std.http.Method.PATCH, mock.last_method.?);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "new.com") == null);
    try std.testing.expect(std.mem.indexOf(u8, mock.last_body.?, "\"employee_count\":\"500\"") != null);

    var queried = try client.queryCompanies(.{ .search = "Acme", .qualified_only = true, .limit = 20 });
    defer queried.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/companies/query", mock.last_url.?);

    var deleted = try client.deleteCompanies(&.{"comp_1"});
    defer deleted.deinit(allocator);
    try std.testing.expectEqualStrings("https://app.autotouch.ai/api/companies/delete", mock.last_url.?);
}

test "HTTP error classification and primaryEmail helper" {
    const allocator = std.testing.allocator;
    var mock = MockTransport{
        .allocator = allocator,
        .status_code = 401,
        .response_body = "{\"detail\":\"Invalid key\"}",
    };
    defer mock.deinit();

    var client = try Client.init(allocator, .{
        .api_key = "bad_key",
        .transport = mock.transport(),
    });
    defer client.deinit();

    try std.testing.expectError(Error.Unauthorized, client.authCheck());
    try std.testing.expectEqual(Error.Forbidden, classifyHttpStatus(403));
    try std.testing.expectEqual(Error.NotFound, classifyHttpStatus(404));
    try std.testing.expectEqual(Error.ValidationFailed, classifyHttpStatus(422));
    try std.testing.expectEqual(Error.RateLimited, classifyHttpStatus(429));
    try std.testing.expectEqual(Error.ServerError, classifyHttpStatus(503));

    var lead = try std.json.parseFromSlice(
        std.json.Value,
        allocator,
        "{\"email_addresses\":[{\"address\":\"a@acme.com\",\"is_primary\":false},{\"address\":\"b@acme.com\",\"is_primary\":true}]}",
        .{},
    );
    defer lead.deinit();
    try std.testing.expectEqualStrings("b@acme.com", primaryEmail(lead.value).?);
}
