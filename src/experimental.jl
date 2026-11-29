"""
    module Experimental

Home for experimental JuliaHub.jl APIs.

!!! warning "Unstable APIs"

    These APIs are considered highly unstable.
    Both JuliaHub platform version changes, and also JuliaHub.jl package changes may break these APIs at any time.
    Depend on them at your own peril.
"""
module Experimental

using UUIDs: UUIDs
import TimeZones

const _DOCS_EXPERIMENTAL_API = """
!!! warning "Unstable API"
    This API is not part of the public API and does not adhere to semantic versioning.

    This APIs is considered highly unstable.
    Both JuliaHub platform version changes, and also JuliaHub.jl package changes may break it at any time.
    Depend on it at your own peril.
"""

"""
    struct Registry

Represents a Julia package registry on JuliaHub.

$(_DOCS_EXPERIMENTAL_API)
"""
struct Registry
    uuid::UUIDs.UUID
    name::String
end

"""
    struct RegistryCommit

A git commit reported for a registry by [`JuliaHub.Experimental.registry_sync_status`](@ref).

* `sha :: String`
* `time :: TimeZones.ZonedDateTime`
* `message :: String`

$(_DOCS_EXPERIMENTAL_API)
"""
struct RegistryCommit
    sha::String
    time::TimeZones.ZonedDateTime
    message::String
end

function Base.show(io::IO, commit::RegistryCommit)
    print(io, commit.sha)
end

"""
    struct RegistrySyncInfo

Synchronization state of one registry, as returned in
[`JuliaHub.Experimental.RegistrySyncStatus`](@ref)`.registries`.

JuliaHub 26.4 and earlier report `basic_sync_last_update` and `basic_sync_next_update`.
Later releases report what the registry is serving (`mirrored_at`, `synced_commit`,
`upstream_commit`, `pending_commits`, and the hold and schedule fields). A field the
server omits, or sends as JSON `null`, is `nothing` here, so one struct parses both
response shapes.

* `basic_sync_last_update :: Union{Nothing, TimeZones.ZonedDateTime}`
* `basic_sync_next_update :: Union{Nothing, TimeZones.ZonedDateTime}`
* `enabled :: Union{Nothing, Bool}`
* `mirrored_at :: Union{Nothing, TimeZones.ZonedDateTime}`
* `synced_commit :: Union{Nothing, RegistryCommit}`
* `upstream_commit :: Union{Nothing, RegistryCommit}`
* `pending_commits :: Union{Nothing, Int}`
* `hold_reason :: Union{Nothing, String}`: `"cooldown"` or `"pickup_window"` when new
  commits have been fetched but are not being served yet.
* `held_until :: Union{Nothing, TimeZones.ZonedDateTime}`
* `cooldown_hours :: Union{Nothing, Float64}`
* `sync_schedule :: Union{Nothing, Dict{String, Any}}`: the registry's own schedule
  (`days`, `start_hour`, `end_hour`, `timezone`, `interval_sec`) when it has one.
* `pickup_window :: Union{Nothing, Dict{String, Any}}`: the registry's pickup window
  (`days`, `start_hour`, `end_hour`, `timezone`) when it has one.

$(_DOCS_EXPERIMENTAL_API)
"""
struct RegistrySyncInfo
    basic_sync_last_update::Union{Nothing, TimeZones.ZonedDateTime}
    basic_sync_next_update::Union{Nothing, TimeZones.ZonedDateTime}
    enabled::Union{Nothing, Bool}
    mirrored_at::Union{Nothing, TimeZones.ZonedDateTime}
    synced_commit::Union{Nothing, RegistryCommit}
    upstream_commit::Union{Nothing, RegistryCommit}
    pending_commits::Union{Nothing, Int}
    hold_reason::Union{Nothing, String}
    held_until::Union{Nothing, TimeZones.ZonedDateTime}
    cooldown_hours::Union{Nothing, Float64}
    sync_schedule::Union{Nothing, Dict{String, Any}}
    pickup_window::Union{Nothing, Dict{String, Any}}
end

function Base.show(io::IO, info::RegistrySyncInfo)
    print(io, "RegistrySyncInfo(")
    if !isnothing(info.mirrored_at)
        print(io, "mirrored_at=", info.mirrored_at)
    elseif !isnothing(info.basic_sync_last_update)
        print(io, "last_update=", info.basic_sync_last_update)
    else
        print(io, "no timestamp")
    end
    print(io, ")")
end

"""
    struct RegistrySyncStatus

Platform-wide registry synchronization state, as returned by
[`JuliaHub.Experimental.registry_sync_status`](@ref).

Package sync (`basic_sync_*`) is the phase that makes new package versions installable.
`docs_sync_*` is documentation generation, and `osv_sync_*` is the vulnerability database
(present from JuliaHub 26.4). A `*_time_finish` value moves forward only when that phase
completes successfully, so its age is how stale the platform is. Timestamps are converted
to the local timezone, and digits past milliseconds are truncated. JSON `null`, and fields
a JuliaHub version does not send, are `nothing`.

* `running :: Bool`: whether any phase is in progress.
* `basic_sync_running :: Bool`
* `docs_sync_running :: Bool`
* `osv_sync_running :: Union{Nothing, Bool}`
* `basic_sync_time_start :: Union{Nothing, TimeZones.ZonedDateTime}`
* `basic_sync_time_finish :: Union{Nothing, TimeZones.ZonedDateTime}`
* `docs_sync_time_start :: Union{Nothing, TimeZones.ZonedDateTime}`
* `docs_sync_time_finish :: Union{Nothing, TimeZones.ZonedDateTime}`
* `osv_sync_time_start :: Union{Nothing, TimeZones.ZonedDateTime}`
* `osv_sync_time_finish :: Union{Nothing, TimeZones.ZonedDateTime}`
* `latest :: Union{Nothing, String}`: a human-readable age of `basic_sync_time_finish`,
  kept for compatibility. Prefer `basic_sync_time_finish`.
* `sync_request_queued :: Bool`: whether a triggered sync is waiting to start.
* `auto_sync :: Union{Nothing, Bool}`: whether scheduled synchronization is enabled.
  Present after JuliaHub 26.4.
* `default_sync_interval_sec :: Union{Nothing, Int}`: the default interval between cycles.
  Present after JuliaHub 26.4.
* `registries :: Dict{String, RegistrySyncInfo}`: one entry per configured registry,
  keyed by registry name.

$(_DOCS_EXPERIMENTAL_API)
"""
struct RegistrySyncStatus
    running::Bool
    basic_sync_running::Bool
    docs_sync_running::Bool
    osv_sync_running::Union{Nothing, Bool}
    basic_sync_time_start::Union{Nothing, TimeZones.ZonedDateTime}
    basic_sync_time_finish::Union{Nothing, TimeZones.ZonedDateTime}
    docs_sync_time_start::Union{Nothing, TimeZones.ZonedDateTime}
    docs_sync_time_finish::Union{Nothing, TimeZones.ZonedDateTime}
    osv_sync_time_start::Union{Nothing, TimeZones.ZonedDateTime}
    osv_sync_time_finish::Union{Nothing, TimeZones.ZonedDateTime}
    latest::Union{Nothing, String}
    sync_request_queued::Bool
    auto_sync::Union{Nothing, Bool}
    default_sync_interval_sec::Union{Nothing, Int}
    registries::Dict{String, RegistrySyncInfo}
end

function Base.show(io::IO, status::RegistrySyncStatus)
    n = length(status.registries)
    print(io, "RegistrySyncStatus(", n, " ", n == 1 ? "registry" : "registries", ")")
end

function Base.show(io::IO, ::MIME"text/plain", status::RegistrySyncStatus)
    print(io, "JuliaHub.Experimental.RegistrySyncStatus")
    print(io, "\n running: ", status.running)
    print(io, "\n package sync running: ", status.basic_sync_running)
    print(io, "\n queued: ", status.sync_request_queued)
    finish = status.basic_sync_time_finish
    print(io, "\n package sync finished: ", isnothing(finish) ? "never" : finish)
    names = sort!(collect(keys(status.registries)))
    print(io, "\n registries: ", isempty(names) ? "none" : join(names, ", "))
end

function registries end
function register_package end
function sync_registries end
function registry_sync_status end
function wait_registry_sync end

end
