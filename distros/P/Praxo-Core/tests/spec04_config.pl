use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use Test::More;
use Spec04Support;
use Praxo::Contract04::Config ();
use Praxo::Experimental::PortableConfig ();

my $root = $ENV{PRAXO_SPEC_ROOT} // "$FindBin::Bin/../../../spec";
my $manifest = fixture('contract-0.4.0/config-manifest.json');
my @effects;
my $model = Spec04Support::Model->new([{content => 'done'}]);
my $bindings = {
    model => sub { $model },
    tool => sub { my $name = $_[0]; Praxo::Agent::FuncTool->new($name, $name, sub {
        push @effects, $name; return $_[0];
    }) },
    policy => sub { sub { Praxo::Models::decision(allowed => 1) } },
    supports_capability => sub { 1 }, supports_extension => sub { 1 }, extension => sub { },
    mcp_server => sub { { id => $_[0], binding => $_[1], capabilities => ['tools.list','tools.call'] } },
};
my %pairs;
for my $c (@{ $manifest->{cases} }) {
    my $bytes = read_bytes("$root/portable-config/$c->{file}");
    $bytes =~ s/"contractVersion": "0.3.0"/"contractVersion": "0.4.0"/g;
    my ($assembly, $error);
    eval { $assembly = Praxo::Contract04::Config::load($bytes, $bindings,
        { allow_no_policy => $c->{hostAllowNoPolicy}, installed_contract => '0.4.0' }); 1 } or $error = $@;
    is($assembly ? 1 : 0, $c->{valid} ? 1 : 0, "manifest $c->{file}")
        or diag(explain($error));
    my %actual = map { ("$_->{stage}/$_->{code}" => 1) } @{ ref($error) eq 'HASH' ? $error->{diagnostics} : [] };
    for my $expect (@{ $c->{expect} }) {
        my $pair = "$expect->{stage}/$expect->{code}";
        $pairs{$pair} = 1;
        ok($actual{$pair}, "$c->{file} $pair") or diag(explain($error));
    }
    if ($assembly) {
        $model->{steps} = [{content => 'done'}];
        is($assembly->run(session(), 'go')->{output}, 'done', "$c->{file} assembled Agent executes");
        $assembly->release;
    }
}
is(scalar(@{ $manifest->{cases} }), 40, '40 manifest cases');
diag('manifest diagnostic pairs: ' . join(', ', sort keys %pairs));
my $scenarios = fixture('contract-0.4.0/configuration.json');
for my $c (@{ $scenarios->{cases} }) {
    my $doc = clone($scenarios->{document});
    $doc->{mcpServers}[0]{required} = $c->{required} if exists $c->{required};
    $doc->{mcpServers}[0]{command} = $c->{inlineCommand} if exists $c->{inlineCommand};
    my $b = clone($scenarios->{binding});
    $b->{binding} = 'mcp.other.v1' if $c->{bindings} eq 'mismatched';
    $b->{capabilities} = ['tools.list'] if $c->{bindings} eq 'missing-capability';
    my %caps = map { $_ => 1 } @{ $c->{hostCapabilities} // ['final-tool-reauthorization'] };
    my %host = (%$bindings, supports_capability => sub { $caps{$_[0]} },
        mcp_server => sub { $c->{bindings} eq 'absent' ? undef : $b });
    my ($assembly, $error);
    eval { $assembly = Praxo::Contract04::Config::load(Praxo::Json::stringify($doc), \%host,
        { installed_contract => $c->{installedContract} // '0.4.0' }); 1 } or $error = $@;
    my $decision = 'accepted';
    if ($error) {
        my $d = $error->{diagnostics}[0];
        $decision = $d->{stage} eq 'parse' || $d->{stage} eq 'schema' ? 'schema-denied'
            : $d->{code} eq 'CONFIG_CONTRACT_UNSUPPORTED' ? 'contract-denied'
            : $d->{code} eq 'CONFIG_CAPABILITY_UNSUPPORTED' ? 'capability-denied' : 'binding-denied';
    }
    is_deeply({ decision => $decision, skipped => $assembly ? $assembly->report->{skipped_mcp_servers} : [] },
        $c->{expect}, $c->{id});
    $assembly->release if $assembly;
}
is(scalar(@{ $scenarios->{cases} }), 8, '8 shared configuration cases');
my $base = read_bytes("$root/portable-config/example.catalog-read.json");
my $legacy = eval { Praxo::Experimental::PortableConfig::load($base, $bindings) };
ok($legacy, 'legacy 0.3 loader still accepts 0.3 document');
$base =~ s/"contractVersion": "0.3.0"/"contractVersion": "0.4.0"/g;
my $new_in_old = eval { Praxo::Experimental::PortableConfig::load($base, $bindings) };
ok(!$new_in_old, 'legacy loader rejects 0.4 document');
for my $denied (0, 1) {
    @effects = ();
    $model->{steps} = [{ toolCalls => [{id => 'c1', name => 'catalog.lookup', arguments => {}}] }, {content => 'done'}];
    my %host = (%$bindings, policy => sub { sub {
        Praxo::Models::decision(allowed => !($denied && $_[0]{kind} eq 'tool.invoke'));
    } });
    my $a = Praxo::Contract04::Config::load($base, \%host, {installed_contract => '0.4.0'});
    my $ok = eval { $a->run(session(), 'go'); 1 };
    is($ok ? 1 : 0, $denied ? 0 : 1, "configured allow/deny $denied");
    is(scalar(@effects), $denied ? 0 : 1, "configured effects $denied");
    $a->release;
}
for my $number ('0', '-1', 'true', '1.0', '2147483648', '"2"') {
    my $d = clone($scenarios->{document});
    $d->{agent}{limits} = {maxSteps => 'SENTINEL'};
    my $bytes = Praxo::Json::stringify($d);
    $bytes =~ s/"SENTINEL"/$number/;
    ok(@{ Praxo::Contract04::Config::validate($bytes) }, "strict maxSteps rejects $number");
}
for my $value ('NaN', 'Infinity', '1e999', '-1e999') {
    my $d = clone($scenarios->{document});
    $d->{extensions} = [{id => 'test.extension.v1', config => {nested => ['SENTINEL']}}];
    my $bytes = Praxo::Json::stringify($d);
    $bytes =~ s/"SENTINEL"/$value/;
    ok(@{ Praxo::Contract04::Config::validate($bytes) }, "nested nonfinite rejected $value");
}
done_testing;
