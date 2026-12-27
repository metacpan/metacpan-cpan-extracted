use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", $FindBin::Bin;
use Test::More;
use Spec04Support;
use Praxo::Core ();

my $root = "$FindBin::Bin/../../..";
my $parity = read_bytes("$root/spec/parity/perl.md");
my $snapshot = read_bytes("$FindBin::Bin/../api/" . Praxo::Core::version() . '.txt');
my $go_version = read_bytes("$root/language/go/VERSION");
$go_version =~ s/\s+\z//;
my $go = read_bytes("$root/language/go/api/$go_version.txt");
my (%symbols, $package, $owner);
for my $line (split /\n/, $go) {
    $line =~ s/\r\z//;
    if ($line =~ m{\A### github\.com/axisvela/praxo-core-go/v2/pkg/(\S+)}) {
        $package = $1;
        $owner = '';
    }
    next unless $package;
    if ($line =~ /\A(?:type|func|const|var) ([A-Z][A-Za-z0-9_]*)\b/) {
        $symbols{"$package.$1"} = 1;
    }
    if ($line =~ /\Afunc \((?:[A-Za-z_][A-Za-z0-9_]*\s+)?\*?([A-Z][A-Za-z0-9_]*)(?:\[[^\]]*\])?\) ([A-Z][A-Za-z0-9_]*)\(/) {
        $symbols{"$package.$1.$2"} = 1;
    }
    $owner = $1 if $line =~ /\Atype ([A-Z][A-Za-z0-9_]*)\b/;
    $owner = '' if $line =~ /\A(?:func|const|var)\b/ || $line =~ /\A\}/;
    if ($line =~ /\A\s+([A-Z][A-Za-z0-9_]*)\b/) {
        $symbols{$owner ? "$package.$owner.$1" : "$package.$1"} = 1;
    }
}
like($parity, qr/^- SPEC_VERSION: 0\.4\.0\r?$/m, 'parity contract matches current release');
like($parity, qr/`perl\/v0\.21\.0`/, 'parity staged source tag');
like($snapshot, qr/^# SPEC_VERSION 0\.4\.0\r?$/m, 'snapshot contract matches current release');
my %seen;
my $rows = 0;
for my $line (split /\n/, $parity) {
    next unless $line =~ /^\|/;
    next if $line =~ /^\| (?:Go symbol|---)/;
    my @cells = split /\|/, $line, -1;
    for (@cells) { s/^\s+|\s+$//g }
    my $symbol = $cells[1];
    $symbol =~ s/`//g;
    ok(!$seen{$symbol}++, "unique parity symbol $symbol");
    ok($symbols{$symbol}, "Go snapshot symbol $symbol");
    like($cells[3], qr/\A(?:parity|partial|planned|n\/a)\z/, "$symbol status");
    like($cells[4], qr/\A(?:P[1-4]|n\/a)\z/, "$symbol phase");
    $rows++;
}
ok($rows > 40, 'complete existing and new parity inventory checked');
for my $file (qw(Assembly Config Delegation)) {
    my $source = read_bytes("$FindBin::Bin/../lib/Praxo/Contract04/$file.pm");
    while ($source =~ /^sub ([a-z][a-z0-9_]*)/mg) {
        my $name = $1;
        my $symbol = "Praxo::Contract04::$file\::$name";
        like($snapshot, qr/^\Q$symbol\E\r?$/m, "public snapshot $symbol");
        like($parity, qr/(?:\Q$symbol\E|`\Q$name\E`)/, "public parity $symbol");
    }
}
diag("Pure Perl parity validation: $rows Go mappings; shared Go test not run because user prohibits new .exe");
done_testing;
