# Tests for the functionality defined in `src/junit_xml.jl` for writing JUnit XML files.
# For tests the output XML files are expected, we rely on reference XML files in `test/references/`.
# This file needs to be run from the base of the `test/` directory.

using Test
using ReTestItems

###
### Helpers
###

using DeepDiffs: deepdiff

# remove things that vary on each run: timestamps, run times, line numbers, repo locations
# or which depend on the Julia VERSION being used
function remove_variables(str)
    # Normalize before matching paths and multiline diagnostics below. Windows
    # separators are printed once in logs and escaped in XML attributes.
    str = replace(str, "\r\n" => "\n", r"test\\{1,2}testfiles\\{1,2}" => "test/testfiles/")
    return replace(str,
        # Replace timestamps and times with "0"
        r" timestamp=\\\"[^\\\"]*\\\"" => " timestamp=\"0\"",
        r" time=\\\"[^\\\"]*\\\"" => " time=\"0\"",
        # Replace tag `value` in a <property> with "0"
        # e.g. "<property name=\"dd_tags[perf.gctime]\" value=\"1.23e-6\"></property>"
        r"(<property name=\"dd_tags\[[^\]]+\]\" value=\")[^\"]*(\"></property>)" => s"\g<1>0\g<2>",
        # Rendered values for failed expressions are version specific. Julia 1.13
        # omits them when displaying comparisons between literal values.
        r"\n *Evaluated:[^\n]*" => "",
        # Omit stacktrace info between "Stacktrace" and the line containing "</error>".
        # Stacktraces are version specific.
        r" Stacktrace:[\s\S]*(?=\n\s*</error)" => " Stacktrace:\n [omitted]",
        # Ignore the full path the test file.
        r" at .*/testfiles/_junit_xml_test" => " at path/to/testfiles/_junit_xml_test",
        r" at .*/testfiles/_retry_tests" => " at path/to/testfiles/_retry_tests",
        r" at .*/testfiles/_skip_tests" => " at path/to/testfiles/_skip_tests",
        # Ignore worker pid
        r"on worker [0-9]*" => "on worker 0",
        # Remove backticks (because backticks were added to some error messages in v1.9+).
        r"`" => "",
        # Remove blank lines in error messages (these were add in v1.9+)
        # https://github.com/JuliaLang/julia/commit/ba1e568966f82f4732f9a906ab186b02741eccb0
        r"\n\n" => "\n",
        # Remove the extra info added to `UndefVarError` messages in Julia v1.11
        # e.g. "UndefVarError: `x` not defined in ..." => "UndefVarError: x not defined"
        # see: https://github.com/JuliaLang/julia/commit/449c7a2504191a96cfd382e0dbc0b40bf922cd6d
        r"UndefVarError: `(?<var>[^`]*)` not defined in (.+)" => s"UndefVarError: \g<var> not defined",
    )
end

function test_reference(reference, comparison)
    if !isfile(reference)
        @warn "Reference files does not exist" reference
        @test false
        return nothing
    end
    a = remove_variables(read(reference, String))
    b = remove_variables(read(comparison, String))
    b = VERSION >= v"1.12" ? replace(b, r" *Suggestion: check for spelling errors or missing imports. *\n" => "") : b
    if a == b
        @test true
        return nothing
    end
    @warn "Reference and comparison files do not match" reference comparison
    println(deepdiff(a, b))
    if isinteractive()
        println("Update reference file? (y/n) [n]")
        answer = lowercase(strip(readline()))
        if startswith(answer, "y")
            mkpath(dirname(reference))
            cp(comparison, reference; force=true)
            println("Reference file updated. Re-run test.")
        end
    end
    # Fail the test, but keep the output short because we've already showed the diff.
    @test :reference == :comparison
end

###
### Tests
###

@testset "junit_xml.jl" verbose=true begin

@testset "Windows reference formatting" begin
    @test remove_variables("test\\testfiles\\_skip_tests.jl\r\n") == "test/testfiles/_skip_tests.jl\n"
    @test remove_variables(raw"test\\testfiles\\_skip_tests.jl") == "test/testfiles/_skip_tests.jl"
    @test remove_variables(raw"unrelated\log") == raw"unrelated\log"
end

@testset "JUnit reference tests" verbose=true begin
    REF_DIR = joinpath(pkgdir(ReTestItems), "test", "references")
    @testset "retries=0, nworkers=$nworkers" for nworkers in (0, 1)
        mktempdir() do dir
            withenv("RETESTITEMS_REPORT_LOCATION" => dir, "RETESTITEMS_NWORKERS" => nworkers) do
                try # Ignore the fact that the `_junit_xml_test.jl` testset has failures/errors.
                    run(`$(Base.julia_cmd()) --project -e 'using ReTestItems; runtests("testfiles/_junit_xml_test.jl"; report=true, retries=0)'`)
                catch
                end
                report = only(filter(endswith("xml"), readdir(dir, join=true)))
                test_reference(joinpath(REF_DIR, "junit_xml_test_report.xml"), report)
            end
        end
    end
    @testset "retries=1, nworkers=$nworkers" for nworkers in (0, 1)
        mktempdir() do dir
            withenv("RETESTITEMS_REPORT_LOCATION" => dir, "RETESTITEMS_NWORKERS" => nworkers) do
                try # Ignore the fact that the `_junit_xml_test.jl` testset has failures/errors.
                    run(`$(Base.julia_cmd()) --project -e 'using ReTestItems; runtests("testfiles/_junit_xml_test.jl"; report=true, retries=1)'`)
                catch
                end
                report = only(filter(endswith("xml"), readdir(dir, join=true)))
                test_reference(joinpath(REF_DIR, "junit_xml_test_report_retries.xml"), report)
            end
        end
    end

    @testset "Correct logs for each retry, nworkers=$nworkers" for nworkers in (0, 1)
        mktempdir() do dir
            withenv("RETESTITEMS_REPORT_LOCATION" => dir, "RETESTITEMS_NWORKERS" => nworkers,
                    "JL_RETESTITEMS_TEST_TMPDIR" => dir) do
                try # Ignore the fact that the `_retry_tests.jl` testset has failures/errors.
                    run(`$(Base.julia_cmd()) --project -e 'using ReTestItems; runtests("testfiles/_retry_tests.jl"; testitem_timeout=5, report=true, retries=2)'`)
                catch
                end
                report = only(filter(endswith("xml"), readdir(dir, join=true)))
                # timeouts are not supported when running without workers, so
                # with 0 workers the "retry tests" that are expected to timeout will pass.
                ref = if nworkers == 0
                    joinpath(REF_DIR, "retry_tests_report_0worker.xml")
                else
                    joinpath(REF_DIR, "retry_tests_report_1worker.xml")
                end
                test_reference(ref, report)
            end
        end
    end
    @testset "skipped testitems" begin
        mktempdir() do dir
            withenv("RETESTITEMS_REPORT_LOCATION" => dir) do
                try # Ignore the fact that the `_skip_tests.jl` testset has failures/errors.
                    run(`$(Base.julia_cmd()) --project -e 'using ReTestItems; runtests("testfiles/_skip_tests.jl"; report=true)'`)
                catch
                end
                report = only(filter(endswith("xml"), readdir(dir, join=true)))
                test_reference(joinpath(REF_DIR, "skipped_tests_report.xml"), report)
            end
        end
    end
end

@testset "Respect `RETESTITEMS_REPORT`" begin
    for report in (true, false)
        mktempdir() do dir
            withenv("RETESTITEMS_REPORT" => report, "RETESTITEMS_REPORT_LOCATION" => dir) do
                runtests("testfiles/_happy_tests.jl"; name="happy 1")
            end
            n_reports = length(filter(endswith("xml"), readdir(dir, join=true)))
            if report
                @test n_reports == 1
            else
                @test n_reports == 0
            end
        end
    end
end

@testset "Set error message appropriately" begin
    using XMLDict
    mktempdir() do dir
        withenv("RETESTITEMS_REPORT_LOCATION" => dir) do
            try # Ignore the fact that the `_junit_error_message_test.jl` testset has failures/errors.
                run(`$(Base.julia_cmd()) --project -e 'using ReTestItems; runtests("testfiles/_junit_error_message_test.jl"; report=true, retries=0)'`)
            catch
            end
        end
        report = read(only(filter(endswith("xml"), readdir(dir, join=true))), String)
        xmldict = XMLDict.parse_xml(report)
        testcases = xmldict["testsuite"]["testcase"]
        @test length(testcases) == 3
        tc1 = testcases[1]
        @test contains(tc1[:name], "one fail")
        @test startswith(tc1["error"][:message], "Test failed")
        @test tc1[:tests] == "3"
        @test tc1[:errors] == "0"
        @test tc1[:failures] == "1"

        tc2 = testcases[2]
        @test contains(tc2[:name], "one error")
        @test startswith(tc2["error"][:message], "Error during test")
        @test tc2[:tests] == "3"
        @test tc2[:errors] == "1"
        @test tc2[:failures] == "0"

        tc3 = testcases[3]
        @test contains(tc3[:name], "error and failure")
        @test startswith(tc3["error"][:message], "Multiple errors")
        @test tc3[:tests] == "3"
        @test tc3[:errors] == "1"
        @test tc3[:failures] == "1"
    end
end

@testset "JUnitCounts produces nonnegative durations" begin
    using ReTestItems: JUnitCounts

    ts = Test.DefaultTestSet("unfinished")
    @test JUnitCounts(ts).time == 0.0

    ReTestItems._set_testset_time_end!(ts, ts.time_start - 1.0)
    @test JUnitCounts(ts).time == 0.0
end

@testset "JUnit properties / DataDog tags" begin
    # The reference tests ensure the properties are written as we expect,
    # BUT they can't test the values (since they will differ between runs)
    # so here we tests the values are written as expected.
    using ReTestItems: JUnitTestCase, JUnitCounts, PerfStats, write_dd_tags
    stats = PerfStats(; allocs=1, bytes=8, gctime=42, compile_time=3e10, recompile_time=2e6)
    tc = JUnitTestCase("name", "id007", JUnitCounts(), stats, nothing, nothing)
    xml = XMLDict.parse_xml(sprint(write_dd_tags, tc))
    props = xml["property"]
    @test contains(props[1][:name], "id")
    @test props[1][:value] == "id007"
    @test contains(props[2][:name], "bytes")
    @test props[2][:value] == "8"
    @test contains(props[3][:name], "allocs")
    @test props[3][:value] == "1"
    # Time values should be converted from Nanoseconds to Seconds, and printed as floats.
    @test contains(props[4][:name], "gctime")
    @test props[4][:value] == "4.2e-8"
    @test contains(props[5][:name], "compile_time")
    @test props[5][:value] == "30.0"
    @test contains(props[6][:name], "recompile_time")
    @test props[6][:value] == "0.002"
end

@testset "Manual JUnitTestSuite/JUnitTestCase" begin
    using ReTestItems: JUnitTestCase, JUnitTestSuite
    using Dates: datetime2unix, DateTime

    function get_test_suite(suite_name, test_name)
        time_start = datetime2unix(DateTime(2023, 01, 15, 16, 42))
        ts = if isdefined(Test, :CURRENT_TESTSET)
            @testset "$test_name" time_start=time_start begin
                @test true
                @testset "inner" begin
                    @test true
                end
            end
        else
            @testset "$test_name" begin
                @test true
                @testset "inner" begin
                    @test true
                end
            end
        end
        # Make the test time deterministic to make testing report output easier
        isdefined(Test, :CURRENT_TESTSET) || (ts.time_start = time_start)
        ReTestItems._set_testset_time_end!(ts, datetime2unix(DateTime(2023, 01, 15, 16, 42, 30)))

        # should be able to construct a TestCase from a TestSet
        tc = JUnitTestCase(ts)
        @test tc isa JUnitTestCase

        # once wrapped in a TestSuite, this should have enough info to write out a report
        suite = JUnitTestSuite(suite_name)
        junit_record!(suite, tc)
        @test suite isa JUnitTestSuite
        return suite
    end
    outer_suite = get_test_suite("manual", "outer1")
    inner_suite = get_test_suite("inner", "outer2")
    junit_record!(outer_suite, inner_suite)

    mktemp() do path, io
        write_junit_file(path, outer_suite)
        report_string = read(io, String)
        expected = """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="manual" timestamp="2023-01-15T16:42:00.0" time="60.0" tests="4" skipped="0" failures="0" errors="0">
        \t<testcase name="outer1" timestamp="2023-01-15T16:42:00.0" time="30.0" tests="2" skipped="0" failures="0" errors="0">
        \t\t<properties>
        \t\t<property name=\"dd_tags[test.id]\" value=\"$(repr(hash("outer1")))\"></property>
        \t\t</properties>
        \t</testcase>
        \t<testcase name="outer2" timestamp="2023-01-15T16:42:00.0" time="30.0" tests="2" skipped="0" failures="0" errors="0">
        \t\t<properties>
        \t\t<property name=\"dd_tags[test.id]\" value=\"$(repr(hash("outer2")))\"></property>
        \t\t</properties>
        \t</testcase>
        </testsuite>
        """
        # leading/trailing whitespace isn't important
        @test strip(report_string) == strip(expected)
    end
end

@testset "Manual JUnitTestSuite/JUnitTestCase with error no logs" begin
    using ReTestItems: JUnitTestCase, JUnitTestSuite
    using Dates: datetime2unix, DateTime

    function get_test_suite(suite_name, test_name)
        time_start = datetime2unix(DateTime(2023, 01, 15, 16, 42))
        ts = if isdefined(Test, :CURRENT_TESTSET)
            @testset "$test_name" time_start=time_start begin
                # would rather make this false, but failing @test makes the ReTestItems test fail as well
                @test true
            end
        else
            @testset "$test_name" begin
                # would rather make this false, but failing @test makes the ReTestItems test fail as well
                @test true
            end
        end
        # Make the test time deterministic to make testing report output easier
        isdefined(Test, :CURRENT_TESTSET) || (ts.time_start = time_start)
        ReTestItems._set_testset_time_end!(ts, datetime2unix(DateTime(2023, 01, 15, 16, 42, 30)))

        # should be able to construct a TestCase from a TestSet
        tc = JUnitTestCase(ts)
        @test tc isa JUnitTestCase

        # once wrapped in a TestSuite, this should have enough info to write out a report
        suite = JUnitTestSuite(suite_name)
        junit_record!(suite, tc)
        @test suite isa JUnitTestSuite
        return suite
    end
    suite = get_test_suite("manual", "test")
    # pretend there is a failure
    suite.counts.failures = 1
    suite.testcases[1].counts.failures = 1

    mktemp() do path, io
        write_junit_file(path, suite)
        report_string = read(io, String)
        expected = """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuite name="manual" timestamp="2023-01-15T16:42:00.0" time="30.0" tests="1" skipped="0" failures="1" errors="0">
        \t<testcase name="test" timestamp="2023-01-15T16:42:00.0" time="30.0" tests="1" skipped="0" failures="1" errors="0">
        \t\t<properties>
        \t\t<property name=\"dd_tags[test.id]\" value=\"$(repr(hash("test")))\"></property>
        \t\t</properties>
        \t\t<error message="Test errored but no error message was captured.">
        \t\t</error>
        \t</testcase>
        </testsuite>
        """
        # leading/trailing whitespace isn't important
        @test strip(report_string) == strip(expected)
    end
end

end # junit_xml.jl testset
