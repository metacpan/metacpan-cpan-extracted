use strict;
use warnings;
use Test::More;
use JSON::PP ();
use IPC::Open3;
use Symbol qw(gensym);
use FindBin;
use File::Spec;

# A fresh interpreter must not depend on another test having loaded the engine.
my $lib = File::Spec->catdir($FindBin::Bin, '..', 'lib');
my $program = <<'PERL';
use strict;
use warnings;
use JQ::Lite;
my $jq = JQ::Lite->new(vars => {v => 7});
my %got;
$got{error_hierarchy} = JQ::Lite::Error::Input->isa('JQ::Lite::Error') ? 1 : 0;
my @engine = qw(JQ/Lite/Runtime.pm JQ/Lite/Parser.pm JQ/Lite/Evaluator.pm JQ/Lite/Filters.pm);
$got{construction_loads} = [map {exists $INC{$_} ? 1 : 0} @engine];
eval {$jq->run_query('{', '.'); 1};
$got{input_error} = ref($@);
$got{identity} = [$jq->run_query('{"data":{"n":2}}', '.')];
$got{identity_loads} = [map {exists $INC{$_} ? 1 : 0} @engine];
$got{field} = [$jq->run_query('{"data":{"n":2}}', '.data.n')];
$got{field_loads_filters} = exists $INC{'JQ/Lite/Filters.pm'} ? 1 : 0;
$got{builtin} = [$jq->run_query('[{"n":1},{"n":2}]', 'map(.n) | add')];
$got{builtin_loads_filters} = exists $INC{'JQ/Lite/Filters.pm'} ? 1 : 0;
$got{variable} = [$jq->run_query('null', '$v')];
my $other = JQ::Lite->new(vars => {v => 5});
$got{other_variable} = [$other->run_query('null', '$v')];
$got{first_variable_again} = [$jq->run_query('null', '$v')];
eval {$jq->run_query('{}', '.['); 1};
$got{parse_error} = ref($@);
$got{after_error} = [$jq->run_query('{}', '.missing')];
$got{empty} = [$jq->run_query('{"items":[]}', '.items[]')];
print JSON::PP->new->canonical->encode(\%got);
PERL

my $err = gensym;
my ($in, $out);
my $pid = open3($in, $out, $err, $^X, "-I$lib", '-e', $program);
close $in;
my ($stdout, $stderr);
{
    local $/;
    $stdout = <$out>;
    $stderr = <$err>;
}
close $out;
close $err;
waitpid($pid, 0);
is($?, 0, 'cold Library process exits successfully');
is($stderr, '', 'cold loading and later query dispatch emit no warnings');
my $got = eval {JSON::PP->new->decode($stdout)};
ok(ref($got) eq 'HASH', 'cold process returned structured observations')
    or BAIL_OUT('cold process failed: ' . ($stderr || $stdout || $@));
is_deeply($got->{construction_loads}, [0,0,0,0], 'construction avoids private engine loading');
is($got->{error_hierarchy}, 1, 'documented exception hierarchy is available before querying');
is($got->{input_error}, 'JQ::Lite::Error::Input', 'first malformed input retains structured input error');
is_deeply($got->{identity}, [{data => {n => 2}}], 'identity works after first-call input error');
is_deeply($got->{identity_loads}, [1,0,0,0], 'identity needs no parser, evaluator or filters');
is_deeply($got->{field}, [2], 'first named path works in the fresh process');
is($got->{field_loads_filters}, 0, 'named path avoids general filter loading');
is_deeply($got->{builtin}, [3], 'first builtin query loads and executes normally');
is($got->{builtin_loads_filters}, 1, 'general filter dispatch becomes available on demand');
is_deeply($got->{variable}, [7], 'variables survive the loading transitions');
is_deeply($got->{other_variable}, [5], 'another instance keeps independent variables');
is_deeply($got->{first_variable_again}, [7], 'later loading does not leak instance state');
is($got->{parse_error}, 'JQ::Lite::Error::Parse', 'parse errors retain their structured class');
is_deeply($got->{after_error}, [undef], 'query after parse error preserves null cardinality');
is_deeply($got->{empty}, [], 'first empty iterator remains an empty stream');
done_testing;
