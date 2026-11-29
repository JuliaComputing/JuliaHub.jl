@testset "JuliaHub.Experimental.registries" begin
    @testset "Basic functionality" begin
        @testset "default registries" begin
            empty!(MOCK_JULIAHUB_STATE)
            Mocking.apply(mocking_patch) do
                registries = JuliaHub.Experimental.registries(DEFAULT_GLOBAL_MOCK_AUTH)
                @test registries isa Vector
                @test length(registries) == 2
                @test any(r -> r.name == "General", registries)
                @test any(r -> r.name == "JuliaComputingRegistry", registries)
                # Verify UUID parsing
                general_idx = findfirst(r -> r.name == "General", registries)
                @test registries[general_idx].uuid ==
                    UUIDs.UUID("23338594-aafe-5451-b93e-139f81909106")
                jc_idx = findfirst(r -> r.name == "JuliaComputingRegistry", registries)
                @test registries[jc_idx].uuid == UUIDs.UUID("bbcd6645-47a4-41f8-a415-d8fc8421bd34")
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end

    @testset "500 server error" begin
        MOCK_JULIAHUB_STATE[:app_packages_registries_status] = 500
        Mocking.apply(mocking_patch) do
            err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registries(
                DEFAULT_GLOBAL_MOCK_AUTH
            )
            @test occursin("Invalid response from JuliaHub", err.value.msg)
            @test occursin("500", err.value.msg)
        end
        empty!(MOCK_JULIAHUB_STATE)
    end

    # Note: we don't filter out registries we can't parse, and instead they stay
    # as `nothing` in the returned array.
    @testset "Invalid registry data" begin
        @testset "missing name field" begin
            MOCK_JULIAHUB_STATE[:app_packages_registries] = [
                Dict("uuid" => "23338594-aafe-5451-b93e-139f81909106", "id" => 1)
            ]
            Mocking.apply(mocking_patch) do
                registries = @test_logs (:error,) JuliaHub.Experimental.registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test length(registries) == 1
                @test registries[1] === nothing
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "missing uuid field" begin
            MOCK_JULIAHUB_STATE[:app_packages_registries] = [
                Dict("name" => "TestRegistry", "id" => 1)
            ]
            Mocking.apply(mocking_patch) do
                registries = @test_logs (:error,) JuliaHub.Experimental.registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test length(registries) == 1
                @test registries[1] === nothing
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "invalid uuid format" begin
            MOCK_JULIAHUB_STATE[:app_packages_registries] = [
                Dict("name" => "TestRegistry1", "uuid" => "not-a-uuid", "id" => 1),
                Dict("name" => "TestRegistry2", "uuid" => "1234", "id" => 2),
                Dict("name" => "TestRegistry3", "uuid" => "", "id" => 3),
            ]
            Mocking.apply(mocking_patch) do
                # tryparse returns nothing for invalid UUIDs, then Registry(nothing, name) throws
                @test_throws MethodError JuliaHub.Experimental.registries(DEFAULT_GLOBAL_MOCK_AUTH)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "wrong data types" begin
            MOCK_JULIAHUB_STATE[:app_packages_registries] = [
                Dict("name" => 123, "uuid" => "23338594-aafe-5451-b93e-139f81909106", "id" => 1),
                Dict(
                    "name" => nothing, "uuid" => "23338594-aafe-5451-b93e-139f81909106", "id" => 2
                ),
            ]
            Mocking.apply(mocking_patch) do
                # Registry constructor expects String for name, throws MethodError for Int64/Nothing
                @test_throws MethodError JuliaHub.Experimental.registries(DEFAULT_GLOBAL_MOCK_AUTH)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end

    @testset "Edge cases" begin
        @testset "mixed valid and invalid registries" begin
            MOCK_JULIAHUB_STATE[:app_packages_registries] = [
                Dict(
                    "name" => "ValidRegistry",
                    "uuid" => "23338594-aafe-5451-b93e-139f81909106",
                    "id" => 1,
                ),
                Dict("name" => "InvalidRegistry", "id" => 2),  # missing uuid
                Dict(
                    "name" => "AnotherValid",
                    "uuid" => "bbcd6645-47a4-41f8-a415-d8fc8421bd34",
                    "id" => 3,
                ),
            ]
            Mocking.apply(mocking_patch) do
                registries = @test_logs (:error,) JuliaHub.Experimental.registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test length(registries) == 3
                @test registries[1] isa JuliaHub.Experimental.Registry
                @test registries[1].name == "ValidRegistry"
                @test registries[2] === nothing
                @test registries[3] isa JuliaHub.Experimental.Registry
                @test registries[3].name == "AnotherValid"
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end
end

@testset "JuliaHub.Experimental registry sync" begin
    function minimal_sync_status(registries=Dict{String, Any}(); kwargs...)
        body = Dict{String, Any}(
            "success" => true,
            "running" => false,
            "basic_sync_running" => false,
            "docs_sync_running" => false,
            "sync_request_queued" => false,
            "registries" => registries,
        )
        for (k, v) in kwargs
            body[string(k)] = v
        end
        return body
    end

    @testset "sync_registries" begin
        @testset "queues every due registry when no names are given" begin
            empty!(MOCK_JULIAHUB_STATE)
            Mocking.apply(mocking_patch) do
                @test JuliaHub.Experimental.sync_registries(DEFAULT_GLOBAL_MOCK_AUTH) === nothing
                @test JuliaHub.Experimental.sync_registries(DEFAULT_GLOBAL_MOCK_AUTH, nothing) ===
                    nothing
                @test JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH, String[]
                ) === nothing
            end
            @test MOCK_JULIAHUB_STATE[:app_sync_start_payload] === nothing
            @test MOCK_JULIAHUB_STATE[:app_sync_start_query] === nothing
            @test endswith(MOCK_JULIAHUB_STATE[:app_sync_start_url], "/app/sync/start")
            @test !occursin('?', MOCK_JULIAHUB_STATE[:app_sync_start_url])
            @test !any(p -> p.first == "Content-Type", MOCK_JULIAHUB_STATE[:app_sync_start_headers])
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "sends registry names in the JSON body" begin
            empty!(MOCK_JULIAHUB_STATE)
            general = JuliaHub.Experimental.Registry(
                UUIDs.UUID("23338594-aafe-5451-b93e-139f81909106"), "General"
            )
            company = "MyCompanyRegistry"
            Mocking.apply(mocking_patch) do
                JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH,
                    Any[general, SubString(company, 1, lastindex(company))],
                )
            end
            body = JSON.parse(MOCK_JULIAHUB_STATE[:app_sync_start_payload])
            @test body == Dict("registries" => ["General", "MyCompanyRegistry"])
            @test MOCK_JULIAHUB_STATE[:app_sync_start_query] === nothing
            @test !occursin('?', MOCK_JULIAHUB_STATE[:app_sync_start_url])
            @test any(
                p -> p.first == "Content-Type" && p.second == "application/json",
                MOCK_JULIAHUB_STATE[:app_sync_start_headers],
            )
            empty!(MOCK_JULIAHUB_STATE)
            Mocking.apply(mocking_patch) do
                JuliaHub.Experimental.sync_registries(DEFAULT_GLOBAL_MOCK_AUTH, "OnlyOne")
            end
            body = JSON.parse(MOCK_JULIAHUB_STATE[:app_sync_start_payload])
            @test body["registries"] == ["OnlyOne"]
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "rejects an empty or invalid registry name" begin
            empty!(MOCK_JULIAHUB_STATE)
            @test_throws ArgumentError JuliaHub.Experimental.sync_registries(
                DEFAULT_GLOBAL_MOCK_AUTH, ""
            )
            @test_throws ArgumentError JuliaHub.Experimental.sync_registries(
                DEFAULT_GLOBAL_MOCK_AUTH, [""]
            )
            err = @test_throws ArgumentError JuliaHub.Experimental.sync_registries(
                DEFAULT_GLOBAL_MOCK_AUTH, [1]
            )
            @test occursin("Experimental.Registry", err.value.msg)
            @test !haskey(MOCK_JULIAHUB_STATE, :app_sync_start_payload)
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "200 with success false is a rejected request" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = Dict(
                "success" => false, "message" => "Could not start package sync"
            )
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.InvalidRequestError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH, "MyCompanyRegistry"
                )
                @test err.value.msg == "Could not start package sync"
            end
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = Dict("success" => false, "message" => "")
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.InvalidRequestError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test err.value.msg == "Could not start package sync"
            end
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = Dict("success" => false)
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.InvalidRequestError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test err.value.msg == "Could not start package sync"
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "internal error and HTTP errors" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = Dict(
                "success" => false,
                "internal_error" => true,
                "message" => "Internal Server Error",
            )
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("Internal Server Error", err.value.msg)
                @test occursin("app/sync/start", err.value.msg)
            end

            MOCK_JULIAHUB_STATE[:app_sync_start_status] = 403
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = "User must be an admin to access route \"/app/sync/start\""
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.PermissionError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH, "MyCompanyRegistry"
                )
                @test err.value.msg == "Unable to start a registry sync"
                @test occursin("/app/sync/start", err.value.response)
            end

            MOCK_JULIAHUB_STATE[:app_sync_start_status] = 401
            Mocking.apply(mocking_patch) do
                @test_throws JuliaHub.InvalidAuthentication JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
            end

            MOCK_JULIAHUB_STATE[:app_sync_start_status] = 500
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = Dict("success" => false)
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("500", err.value.msg)
            end
            MOCK_JULIAHUB_STATE[:app_sync_start_status] = 200
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = "not-json"
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("Invalid JSON", err.value.msg)
            end
            MOCK_JULIAHUB_STATE[:app_sync_start_body] = "[]"
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.sync_registries(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("AbstractDict", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end

    @testset "registry_sync_status" begin
        @testset "JuliaHub 26.4 response" begin
            empty!(MOCK_JULIAHUB_STATE)
            Mocking.apply(mocking_patch) do
                status = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                finish = JuliaHub._parse_tz("2026-09-22T10:04:41.512+00:00")
                @test status isa JuliaHub.Experimental.RegistrySyncStatus
                @test status.running === false
                @test status.basic_sync_running === false
                @test status.docs_sync_running === false
                @test status.osv_sync_running === false
                @test status.basic_sync_time_start ==
                    JuliaHub._parse_tz("2026-09-22T10:00:03.118+00:00")
                @test status.basic_sync_time_finish == finish
                @test status.docs_sync_time_finish ==
                    JuliaHub._parse_tz("2026-09-22T10:05:30.884+00:00")
                @test status.osv_sync_time_finish ==
                    JuliaHub._parse_tz("2026-09-22T10:05:47.090+00:00")
                @test status.latest == "12 minutes ago"
                @test status.sync_request_queued === false
                @test status.auto_sync === nothing
                @test status.default_sync_interval_sec === nothing
                @test sort!(collect(keys(status.registries))) ==
                    ["General", "MyCompanyRegistry"]
                general = status.registries["General"]
                @test general.basic_sync_last_update == finish
                @test general.basic_sync_next_update ==
                    JuliaHub._parse_tz("2026-09-22T10:16:47.090+00:00")
                @test general.enabled === nothing
                @test general.mirrored_at === nothing
                @test general.synced_commit === nothing
                @test general.pending_commits === nothing
                @test general.hold_reason === nothing
                @test general.sync_schedule === nothing
                @test occursin("last_update=", sprint(show, general))
                text = sprint(show, MIME"text/plain"(), status)
                @test occursin("queued: false", text)
                @test occursin("registries: General, MyCompanyRegistry", text)
                @test sprint(show, status) == "RegistrySyncStatus(2 registries)"
            end
            @test MOCK_JULIAHUB_STATE[:app_sync_status_query] === nothing
            @test endswith(MOCK_JULIAHUB_STATE[:app_sync_status_url], "/app/sync/status")
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "post-26.4 response" begin
            empty!(MOCK_JULIAHUB_STATE)
            sha = "4f1c2a9e0b7d8c6a5e4f3d2c1b0a998877665544"
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(
                Dict(
                    "MyCompanyRegistry" => Dict(
                        "enabled" => true,
                        "mirrored_at" => "2026-09-22T10:01:10.204+00:00",
                        "synced_commit" => Dict(
                            "sha" => sha,
                            "time" => "2026-09-22T09:58:00+00:00",
                            "message" => "New version: MyPackage v0.2.0",
                        ),
                        "upstream_commit" => Dict(
                            "sha" => sha,
                            "time" => "2026-09-22T09:58:00+00:00",
                            "message" => "New version: MyPackage v0.2.0",
                        ),
                        "pending_commits" => 0,
                    ),
                    "HeldRegistry" => Dict(
                        "enabled" => true,
                        "mirrored_at" => "2026-09-22T10:01:10.204+00:00",
                        "pending_commits" => 2,
                        "hold_reason" => "cooldown",
                        "held_until" => "2026-09-23T10:01:10+00:00",
                        "cooldown_hours" => 24,
                        "sync_schedule" => Dict(
                            "days" => ["Mon", "Wed"],
                            "start_hour" => 9,
                            "end_hour" => 17,
                            "timezone" => "America/New_York",
                            "interval_sec" => 3600,
                        ),
                        "pickup_window" => Dict(
                            "days" => ["Fri"],
                            "start_hour" => 0,
                            "end_hour" => 8,
                            "timezone" => "UTC",
                        ),
                    ),
                    "DisabledRegistry" => Dict("enabled" => false),
                );
                running=true,
                basic_sync_running=true,
                sync_request_queued=true,
                auto_sync=true,
                default_sync_interval_sec=420,
                latest="None",
                basic_sync_time_finish="2026-09-22T10:04:41.512+00:00",
            )
            Mocking.apply(mocking_patch) do
                status = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test status.running === true
                @test status.basic_sync_running === true
                @test status.sync_request_queued === true
                @test status.auto_sync === true
                @test status.default_sync_interval_sec === 420
                @test status.osv_sync_running === nothing
                @test status.latest == "None"
                @test status.basic_sync_time_finish ==
                    JuliaHub._parse_tz("2026-09-22T10:04:41.512+00:00")
                current = status.registries["MyCompanyRegistry"]
                @test current.enabled === true
                @test current.mirrored_at == JuliaHub._parse_tz("2026-09-22T10:01:10.204+00:00")
                @test current.basic_sync_last_update === nothing
                @test current.pending_commits === 0
                @test current.synced_commit isa JuliaHub.Experimental.RegistryCommit
                @test current.synced_commit.sha == sha
                @test current.synced_commit.message == "New version: MyPackage v0.2.0"
                @test current.synced_commit.time ==
                    JuliaHub._parse_tz("2026-09-22T09:58:00+00:00")
                @test current.upstream_commit.sha == sha
                @test sprint(show, current.synced_commit) == sha
                @test occursin("mirrored_at=", sprint(show, current))
                held = status.registries["HeldRegistry"]
                @test held.pending_commits === 2
                @test held.hold_reason == "cooldown"
                @test held.held_until == JuliaHub._parse_tz("2026-09-23T10:01:10+00:00")
                @test held.cooldown_hours === 24.0
                @test held.sync_schedule["days"] == ["Mon", "Wed"]
                @test held.sync_schedule["timezone"] == "America/New_York"
                @test held.sync_schedule["interval_sec"] === 3600
                @test held.pickup_window["timezone"] == "UTC"
                @test !haskey(held.pickup_window, "interval_sec")
                @test status.registries["DisabledRegistry"].enabled === false
                @test status.registries["DisabledRegistry"].synced_commit === nothing
                @test sprint(show, status.registries["DisabledRegistry"]) ==
                    "RegistrySyncInfo(no timestamp)"
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "sub-millisecond timestamps are truncated" begin
            empty!(MOCK_JULIAHUB_STATE)
            micro = "2026-09-22T10:04:41.512345+00:00"
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(
                Dict(
                    "MyCompanyRegistry" => Dict(
                        "mirrored_at" => "2026-09-22T10:01:10.204999+00:00",
                        "synced_commit" => Dict(
                            "sha" => "abc",
                            "time" => "2026-09-22T09:58:00.100001+00:00",
                            "message" => "New version",
                        ),
                        "held_until" => "2026-09-23T10:01:10.000001+00:00",
                    ),
                );
                basic_sync_time_start=micro,
                basic_sync_time_finish=micro,
                docs_sync_time_finish="2026-09-22T10:05:30.884000+00:00",
            )
            Mocking.apply(mocking_patch) do
                status = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test status.basic_sync_time_start ==
                    JuliaHub._parse_tz("2026-09-22T10:04:41.512+00:00")
                @test status.basic_sync_time_finish == status.basic_sync_time_start
                @test Dates.millisecond(status.docs_sync_time_finish) == 884
                registry = status.registries["MyCompanyRegistry"]
                @test Dates.millisecond(registry.mirrored_at) == 204
                @test Dates.millisecond(registry.synced_commit.time) == 100
                @test Dates.millisecond(registry.held_until) == 0
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "null timestamps and omitted registries" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(;
                basic_sync_time_start=nothing,
                basic_sync_time_finish=nothing,
                docs_sync_time_start=nothing,
                docs_sync_time_finish=nothing,
            )
            Mocking.apply(mocking_patch) do
                status = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test status.basic_sync_time_start === nothing
                @test status.basic_sync_time_finish === nothing
                @test status.docs_sync_time_start === nothing
                @test status.docs_sync_time_finish === nothing
                @test isempty(status.registries)
                text = sprint(show, MIME"text/plain"(), status)
                @test occursin("package sync finished: never", text)
                @test occursin("registries: none", text)
                @test sprint(show, status) == "RegistrySyncStatus(0 registries)"
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(
                Dict("Only" => Dict{String, Any}())
            )
            Mocking.apply(mocking_patch) do
                status = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test sprint(show, status) == "RegistrySyncStatus(1 registry)"
                @test occursin("registries: Only", sprint(show, MIME"text/plain"(), status))
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "invalid status payloads" begin
            empty!(MOCK_JULIAHUB_STATE)
            bad_registries = [
                Dict("enabled" => "yes"),
                Dict("mirrored_at" => 1),
                Dict("pending_commits" => 1.5),
                Dict("pending_commits" => true),
                Dict("cooldown_hours" => "24"),
                Dict("hold_reason" => 1),
                Dict("sync_schedule" => String[]),
                Dict("pickup_window" => 1),
                Dict("synced_commit" => "abc"),
                Dict("synced_commit" => Dict("sha" => "abc")),
                Dict("basic_sync_last_update" => "not-a-timestamp"),
                Dict("upstream_commit" => Dict("sha" => "abc", "time" => "not-a-timestamp")),
            ]
            for fields in bad_registries
                MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(
                    Dict("Bad" => fields)
                )
                Mocking.apply(mocking_patch) do
                    @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                        DEFAULT_GLOBAL_MOCK_AUTH
                    )
                end
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(
                Dict("Bad" => "not-an-object")
            )
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("Bad", err.value.msg)
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = Dict(
                "success" => true, "running" => false
            )
            Mocking.apply(mocking_patch) do
                @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(; success=false)
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test err.value.msg == "Unable to read registry sync status"
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = minimal_sync_status(;
                success=false, message="sync status unavailable"
            )
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test err.value.msg == "sync status unavailable"
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = Dict(
                "success" => false,
                "internal_error" => true,
                "message" => "Internal Server Error",
            )
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("app/sync/status", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "HTTP errors" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_code] = 403
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = "User must be an admin to access route \"/app/sync/status\""
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.PermissionError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test err.value.msg == "Unable to read registry sync status"
                @test occursin("/app/sync/status", err.value.response)
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_code] = 401
            Mocking.apply(mocking_patch) do
                @test_throws JuliaHub.InvalidAuthentication JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_code] = 500
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = Dict("success" => false)
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("500", err.value.msg)
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_code] = 200
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = "not-json"
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("Invalid JSON", err.value.msg)
            end
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = "[]"
            Mocking.apply(mocking_patch) do
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.registry_sync_status(
                    DEFAULT_GLOBAL_MOCK_AUTH
                )
                @test occursin("AbstractDict", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end

    @testset "wait_registry_sync" begin
        start0 = "2026-09-22T10:00:03.118+00:00"
        finish0 = "2026-09-22T10:04:41.512+00:00"
        start1 = "2026-09-22T10:20:00.000+00:00"
        finish1 = "2026-09-22T10:24:00.000+00:00"
        finish2 = "2026-09-22T10:31:00.000+00:00"
        function sync_body(;
            running=false,
            basic_sync_running::Union{Nothing, Bool}=nothing,
            basic_sync_time_start=start0,
            basic_sync_time_finish=finish0,
            sync_request_queued=false,
            kwargs...,
        )
            if basic_sync_running === nothing
                basic_sync_running = running
            end
            return minimal_sync_status(;
                running,
                basic_sync_running,
                basic_sync_time_start,
                basic_sync_time_finish,
                sync_request_queued,
                kwargs...,
            )
        end

        @testset "returns when an idle sync finishes" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; auto_sync=true, default_sync_interval_sec=420),
                sync_body(;
                    running=true,
                    basic_sync_time_start=start1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_running === false
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish1)
                @test status.basic_sync_time_start == JuliaHub._parse_tz(start1)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "ignores a cycle that was already running" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; running=true, auto_sync=true, default_sync_interval_sec=420),
                # The in-flight cycle finishes. Same start time, so this is not the request.
                sync_body(;
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                sync_body(;
                    running=true,
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish2,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test before.basic_sync_running === true
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish2)
                @test status.basic_sync_time_start == JuliaHub._parse_tz(start1)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "a new start time is the queued cycle, even if it is already running" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; running=true, auto_sync=true),
                sync_body(;
                    running=true,
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish2,
                    auto_sync=true,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish2)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "a failed cycle does not count as finished" begin
            empty!(MOCK_JULIAHUB_STATE)
            failed = sync_body(;
                basic_sync_time_start=start1, auto_sync=true, default_sync_interval_sec=420
            )
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; auto_sync=true, default_sync_interval_sec=420), failed
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=0.05
                )
                @test occursin("Timed out", err.value.msg)
                @test occursin("package sync finished", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "times out while the finish time stays put" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; auto_sync=true, default_sync_interval_sec=420)
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                err = @test_throws JuliaHub.JuliaHubError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=0.05
                )
                @test occursin("Timed out after 0.05 seconds", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "JuliaHub 26.4 ignores a request made while one is queued" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = sync_body(; sync_request_queued=true)
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                err = @test_throws JuliaHub.InvalidRequestError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test occursin("already queued", err.value.msg)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "a later release still waits when a request is already queued" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(;
                    sync_request_queued=true, auto_sync=true, default_sync_interval_sec=420
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test before.sync_request_queued === true
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish1)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "a finish time with the same start is the previous cycle" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(; auto_sync=true, default_sync_interval_sec=420),
                # Previous cycle's finish lands late. The start time did not change.
                sync_body(;
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish2,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test before.basic_sync_running === false
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_time_start == JuliaHub._parse_tz(start1)
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish2)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "an older finish time is not a completed cycle" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_script] = [
                sync_body(;
                    basic_sync_time_finish=finish1,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                # New start, but the finish field went backwards. That is not this cycle.
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish0,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
                sync_body(;
                    basic_sync_time_start=start1,
                    basic_sync_time_finish=finish2,
                    auto_sync=true,
                    default_sync_interval_sec=420,
                ),
            ]
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                status = JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=5
                )
                @test status.basic_sync_time_start == JuliaHub._parse_tz(start1)
                @test status.basic_sync_time_finish == JuliaHub._parse_tz(finish2)
            end
            empty!(MOCK_JULIAHUB_STATE)
        end

        @testset "rejects a non-positive timeout" begin
            empty!(MOCK_JULIAHUB_STATE)
            MOCK_JULIAHUB_STATE[:app_sync_status_body] = sync_body(; auto_sync=true)
            Mocking.apply(mocking_patch) do
                before = JuliaHub.Experimental.registry_sync_status(DEFAULT_GLOBAL_MOCK_AUTH)
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=-1, maxtime=5
                )
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=0
                )
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=Inf, maxtime=5
                )
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=Inf
                )
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=NaN, maxtime=5
                )
                @test_throws ArgumentError JuliaHub.Experimental.wait_registry_sync(
                    DEFAULT_GLOBAL_MOCK_AUTH, before; interval=0, maxtime=NaN
                )
            end
            empty!(MOCK_JULIAHUB_STATE)
        end
    end
end
