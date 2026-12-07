use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
plan skip_all=>'service refuses root' if !$< || !$>;
my $dir=tempdir(CLEANUP=>1);
make_path("$dir/data/applications","$dir/home");
local $ENV{XDG_DATA_HOME}="$dir/data";
local $ENV{XDG_DATA_DIRS}="$dir/data";
local $ENV{HOME}="$dir/home";
open my $fh,'-|',$^X,(map {'-I'.$_} grep {!ref} @INC),
    'tools/benchmark.pl','--no-x11','--seconds','0.1'
    or die "benchmark: $!";
my $output=do {local $/; <$fh>};
ok close($fh),'benchmark exits successfully';
like $output,qr/Service startup to first ping: \d+\.\d+ ms/,'startup measured';
like $output,qr/^\s*Service\s+\d+\s+/m,'service resources measured';
like $output,qr/^\s*Total\s+-\s+/m,'total measured';
unlike $output,qr/^X11 worker\s+\d+/m,'headless run has no worker';
done_testing;
