function _parse_registry(registry_dict::AbstractDict)
    name, uuid = try
        registry_dict["name"], tryparse(UUIDs.UUID, registry_dict["uuid"])
    catch e
        @error "Invalid registry value in API response" exception = (e, catch_backtrace())
        return nothing
    end
    return Experimental.Registry(uuid, name)
end

"""
    JuliaHub.Experimental.registries() -> Vector{Experimental.Registry}

Return the list of registries configured on the JuliaHub instance.

$(Experimental._DOCS_EXPERIMENTAL_API)
"""
function Experimental.registries(auth::Authentication)
    # NOTE: this API endpoint is not considered stable as of now
    r = _restcall(auth, :GET, ("app", "packages", "registries"), nothing)
    if r.status != 200 || !r.json["success"]
        throw(JuliaHubError("Invalid response from JuliaHub (code $(r.status))\n$(r.body)"))
    end
    _parse_registry.(r.json["registries"])
end

"""
    JuliaHub.Experimental.register_package(
        auth::Authentication,
        registry::Union{AbstractString, Registry},
        repository_url::AbstractString;
        # Optional keyword arguments:
        [notes::AbstractString,]
        [branch::AbstractString,]
        [subdirectory::AbstractString,]
        [git_server_type::AbstractString]
    ) -> String | Nothing

Initiates a registration PR of the package at `repository_url` in
Returns the URL of the registry PR, or `nothing` if the registration failed.

# Example

```
using JuliaHub
auth = JuliaHub.authenticate("juliahub.com")
JuliaHub._registries(auth)

r = JuliaHub.Experimental.register_package(
    auth,
    "MyInternalRegistry",
    "https://github.com/MyUser/MyPackage.jl";
    notes = "This was initiated via JuliaHub.jl",
)
```

$(Experimental._DOCS_EXPERIMENTAL_API)
"""
function Experimental.register_package(
    auth::Authentication,
    registry::Union{AbstractString, Experimental.Registry},
    repository_url::AbstractString;
    notes::Union{AbstractString, Nothing}=nothing,
    branch::Union{AbstractString, Nothing}=nothing,
    subdirectory::AbstractString="",
    git_server_type::Union{AbstractString, Nothing}=nothing,
)
    if !isnothing(branch) && isempty(branch)
        throw(ArgumentError("branch can not be an empty string"))
    end
    git_server_type = if isnothing(git_server_type)
        if startswith(repository_url, "https://github.com")
            "github"
        else
            throw(
                ArgumentError(
                    "Unable to determine git_server_type for repository: $(repository_url)"
                ),
            )
        end
    else
        git_server_type
    end
    # Interpret the registry argument
    registry_name::String = if isa(registry, Experimental.Registry)
        registry.name
    else
        String(registry)
    end
    # Do the package registration POST request.
    # NOTE: this API endpoint is not considered stable as of now
    body = Dict(
        "requests" => [
            Dict(
                "registry_name" => registry_name,
                "repo_url" => repository_url,
                "branch" => something(branch, ""),
                "notes" => something(notes, ""),
                "subdir" => subdirectory,
                "git_server_type" => git_server_type,
            ),
        ],
    )
    r = _restcall(
        auth,
        :POST,
        ("app", "registrator", "register"),
        JSON.json(body);
        headers=["Content-Type" => "application/json"],
    )
    if r.status != 200
        throw(JuliaHubError("Invalid response from JuliaHub (code $(r.status))\n$(r.body)"))
    elseif !r.json["success"]
        error_message = get(get(r.json, "message", Dict()), "error", nothing)
        if isnothing(error_message)
            throw(JuliaHubError("Invalid response from JuliaHub (code $(r.status))\n$(r.body)"))
        end
        throw(InvalidRequestError(error_message))
    end
    id, message = r.json["id"], r.json["message"]
    @info "Initiated registration in $(registry_name)" id message repository_url
    sleep(1) # registration won't go through right away anyway
    status = _registration_status(auth, id)
    δt = 2
    while status.state == "pending"
        sleep(δt)
        δt = min(δt * 2, 10) # double the sleep time, to a max of 10s
        status = _registration_status(auth, id)
        if status.state == "pending"
            @info ".. waiting for registration to succeed" status.message
        end
    end
    if status.state != "success"
        @error "Registration failed ($id)" status.state status.message
        return nothing
    end
    return status.message
end

struct _RegistrationStatus
    state::String
    message::String
end

function _registration_status(auth::Authentication, id::AbstractString)
    # NOTE: this API endpoint is not considered stable as of now
    r = _restcall(
        auth,
        :POST,
        ("app", "registrator", "status"),
        JSON.json(Dict(
            "id" => id
        ));
        headers=["Content-Type" => "application/json"],
    )
    if r.status != 200 || !r.json["success"]
        throw(JuliaHubError("Invalid response from JuliaHub (code $(r.status))\n$(r.body)"))
    end
    return _RegistrationStatus(r.json["state"], r.json["message"])
end

# Registry sync: https://help.juliahub.com/juliahub/stable/registering/sync_api.html
function _json_type_message(msg::AbstractString, key, value, expected::AbstractString)
    return """
    $msg
    Invalid JSON returned by the server: `$key` of type `$(typeof(value))`, expected $expected.
    """
end

# Missing keys and JSON null both mean "the server did not provide a value".
function _json_optional(json::AbstractDict, key::AbstractString)
    haskey(json, key) || return nothing
    value = json[key]
    value === nothing && return nothing
    return value
end

function _optional_tz(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    value isa AbstractString ||
        throw(JuliaHubError(_json_type_message(msg, key, value, "a timestamp string or null")))
    return _parse_tz(value; msg)
end

function _optional_bool(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    value isa Bool || throw(JuliaHubError(_json_type_message(msg, key, value, "Bool or null")))
    return value
end

function _optional_int(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    if !(value isa Integer) || value isa Bool
        throw(JuliaHubError(_json_type_message(msg, key, value, "an integer or null")))
    end
    return Int(value)
end

function _optional_float(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    if !(value isa Real) || value isa Bool
        throw(JuliaHubError(_json_type_message(msg, key, value, "a number or null")))
    end
    return Float64(value)
end

function _optional_string(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    value isa AbstractString ||
        throw(JuliaHubError(_json_type_message(msg, key, value, "a string or null")))
    return String(value)
end

function _optional_dict(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    value isa AbstractDict ||
        throw(JuliaHubError(_json_type_message(msg, key, value, "an object or null")))
    out = Dict{String, Any}()
    for (k, v) in value
        out[String(k)] = v
    end
    return out
end

function _optional_commit(json::AbstractDict, key::AbstractString; msg::AbstractString)
    value = _json_optional(json, key)
    isnothing(value) && return nothing
    value isa AbstractDict ||
        throw(JuliaHubError(_json_type_message(msg, key, value, "an object or null")))
    sha = _get_json(value, "sha", String; msg)
    time = _parse_tz(_get_json(value, "time", String; msg); msg)
    message = _get_json(value, "message", String; msg)
    return Experimental.RegistryCommit(sha, time, message)
end

function _parse_registry_sync_info(json::AbstractDict)
    msg = "Invalid registry sync status"
    return Experimental.RegistrySyncInfo(
        _optional_tz(json, "basic_sync_last_update"; msg),
        _optional_tz(json, "basic_sync_next_update"; msg),
        _optional_bool(json, "enabled"; msg),
        _optional_tz(json, "mirrored_at"; msg),
        _optional_commit(json, "synced_commit"; msg),
        _optional_commit(json, "upstream_commit"; msg),
        _optional_int(json, "pending_commits"; msg),
        _optional_string(json, "hold_reason"; msg),
        _optional_tz(json, "held_until"; msg),
        _optional_float(json, "cooldown_hours"; msg),
        _optional_dict(json, "sync_schedule"; msg),
        _optional_dict(json, "pickup_window"; msg),
    )
end

function _parse_registry_sync_status(json::AbstractDict)
    msg = "Invalid registry sync status"
    raw = _get_json(json, "registries", AbstractDict; msg)
    registries = Dict{String, Experimental.RegistrySyncInfo}()
    for (name, value) in raw
        value isa AbstractDict || throw(
            JuliaHubError(
                """
                $msg
                Registry `$name` is `$(typeof(value))`, expected an object.
                """,
            ),
        )
        registries[String(name)] = _parse_registry_sync_info(value)
    end
    return Experimental.RegistrySyncStatus(
        _get_json(json, "running", Bool; msg),
        _get_json(json, "basic_sync_running", Bool; msg),
        _get_json(json, "docs_sync_running", Bool; msg),
        _optional_bool(json, "osv_sync_running"; msg),
        _optional_tz(json, "basic_sync_time_start"; msg),
        _optional_tz(json, "basic_sync_time_finish"; msg),
        _optional_tz(json, "docs_sync_time_start"; msg),
        _optional_tz(json, "docs_sync_time_finish"; msg),
        _optional_tz(json, "osv_sync_time_start"; msg),
        _optional_tz(json, "osv_sync_time_finish"; msg),
        _optional_string(json, "latest"; msg),
        _get_json(json, "sync_request_queued", Bool; msg),
        _optional_bool(json, "auto_sync"; msg),
        _optional_int(json, "default_sync_interval_sec"; msg),
        registries,
    )
end

_registry_sync_name(registry::Experimental.Registry) = _registry_sync_name(registry.name)
function _registry_sync_name(registry::AbstractString)
    name = String(registry)
    isempty(name) && throw(ArgumentError("registry name can not be an empty string"))
    return name
end
function _registry_sync_name(registry)
    throw(
        ArgumentError(
            "registry must be a string or an Experimental.Registry, got $(typeof(registry))"
        ),
    )
end

"""
    JuliaHub.Experimental.sync_registries(
        auth::Authentication,
        [registries::AbstractVector]
    ) -> Nothing

    JuliaHub.Experimental.sync_registries(
        auth::Authentication,
        registry::Union{AbstractString, Experimental.Registry}
    ) -> Nothing

Ask JuliaHub to synchronize package registries now.

`registries` names the registries to sync, as strings or
[`JuliaHub.Experimental.Registry`](@ref) objects. Names must match the keys of
[`JuliaHub.Experimental.RegistrySyncStatus`](@ref)`.registries`. An empty
list, or no list, omits the request body, which syncs every registry that is currently
due. The names are sent as a JSON body (`{"registries": [...]}`) and never as a query
string: a query string would replace the body.

The call is asynchronous. Returning means the request was queued, not that the sync has
finished. To wait for it, record `basic_sync_time_finish` from
[`JuliaHub.Experimental.registry_sync_status`](@ref) first, then poll until that timestamp
changes. It only moves forward. On JuliaHub versions after 26.4,
`registries[name].mirrored_at` is the
per-registry equivalent. A finished cycle has fetched the registry; a version held back
by `hold_reason` is not installable until the hold ends. Disabled registries are never
synced, even when named.

On JuliaHub 26.4 and earlier, only one request can be waiting. A second request made
while `sync_request_queued` is `true` is accepted but ignored, including its registry
list. Later releases queue every request and combine the lists.

A 200 response with `success` set to `false` (the message is `Could not start package
sync`) throws an [`InvalidRequestError`](@ref). A 403 throws a [`PermissionError`](@ref).
The body may say that the user must be an admin; the access that is actually required is
the `package.syncstatus` API set, which is granted to all users by default.

See the [registry sync API](https://help.juliahub.com/juliahub/stable/registering/sync_api.html).

# Example

```
using JuliaHub
auth = JuliaHub.authenticate("juliahub.com")
JuliaHub.Experimental.sync_registries(auth, "MyCompanyRegistry")
```

$(Experimental._DOCS_EXPERIMENTAL_API)
"""
function Experimental.sync_registries(
    auth::Authentication, registries::Union{Nothing, AbstractVector}=nothing
)
    names = if isnothing(registries)
        String[]
    else
        String[_registry_sync_name(registry) for registry in registries]
    end
    payload = isempty(names) ? nothing : JSON.json(Dict("registries" => names))
    headers = isnothing(payload) ? nothing : ["Content-Type" => "application/json"]
    r = _restcall(auth, :POST, ("app", "sync", "start"), payload; headers)
    if r.status != 200
        _throw_invalidresponse(r; msg="Unable to start a registry sync")
    end
    _check_internal_error(r; var="app/sync/start")
    msg = "Unable to start a registry sync"
    success = _get_json(r.json, "success", Bool; msg)
    if !success
        message = _get_json_or(r.json, "message", String, "Could not start package sync"; msg)
        if isempty(message)
            message = "Could not start package sync"
        end
        throw(InvalidRequestError(message))
    end
    return nothing
end

function Experimental.sync_registries(
    auth::Authentication, registry::Union{AbstractString, Experimental.Registry}
)
    return Experimental.sync_registries(auth, [registry])
end

"""
    JuliaHub.Experimental.registry_sync_status(
        auth::Authentication
    ) -> Experimental.RegistrySyncStatus

Read the synchronization state of every registry configured on the JuliaHub instance.

The response shape depends on the JuliaHub version. See
[`JuliaHub.Experimental.RegistrySyncStatus`](@ref) and
[`JuliaHub.Experimental.RegistrySyncInfo`](@ref) for which fields are present. A 200
response with `success` set to `false` throws a [`JuliaHubError`](@ref). A 403 throws a
[`PermissionError`](@ref); see [`JuliaHub.Experimental.sync_registries`](@ref) for which
permission that
requires.

See the [registry sync API](https://help.juliahub.com/juliahub/stable/registering/sync_api.html).

# Example

```
using JuliaHub
auth = JuliaHub.authenticate("juliahub.com")
status = JuliaHub.Experimental.registry_sync_status(auth)
status.basic_sync_time_finish
status.registries["MyCompanyRegistry"]
```

$(Experimental._DOCS_EXPERIMENTAL_API)
"""
function Experimental.registry_sync_status(auth::Authentication)
    r = _restcall(auth, :GET, ("app", "sync", "status"), nothing)
    if r.status != 200
        _throw_invalidresponse(r; msg="Unable to read registry sync status")
    end
    _check_internal_error(r; var="app/sync/status")
    msg = "Unable to read registry sync status"
    success = _get_json(r.json, "success", Bool; msg)
    if !success
        message = _get_json_or(r.json, "message", String, ""; msg)
        throw(JuliaHubError(isempty(message) ? msg : message))
    end
    return _parse_registry_sync_status(r.json)
end
