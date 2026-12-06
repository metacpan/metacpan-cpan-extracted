use strict;
use warnings;
use utf8;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use Encode qw(decode);
use JSON::PP ();

my $script = File::Spec->catfile('bin', 'wer-cer-ru');
plan skip_all => 'bin/wer-cer-ru not found' unless -f $script;

my $dir = tempdir(CLEANUP => 1);
my $ref = File::Spec->catfile($dir, 'ref.txt');
my $hyp = File::Spec->catfile($dir, 'hyp.txt');
for ([$ref, "\x{FEFF}мама мыла раму"], [$hyp, 'мама мыла рамы']) {
    open my $fh, '>:encoding(UTF-8)', $_->[0] or die "$_->[0]: $!";
    print $fh $_->[1];
    close $fh;
}

my @inc = map { "-I$_" } grep { -d } qw(blib/lib lib);
sub run { my $cmd = join ' ', map { qq{"$_"} } $^X, @inc, $script, @_; return decode('UTF-8', scalar qx{$cmd}) }

my $out = run($ref, $hyp);
like $out, qr/^WER 33,3 %/, 'plain report';
like $out, qr/1× раму → рамы/, 'top substitutions';

my $json = JSON::PP->new->decode(run($ref, $hyp, '--json'));
is $json->{substitutions}, 1, 'json substitutions';
is $json->{words}, 3, 'json words';

like run($ref, $hyp, '--ops'), qr/мама мыла \[раму→рамы\]/, 'alignment';

done_testing;
