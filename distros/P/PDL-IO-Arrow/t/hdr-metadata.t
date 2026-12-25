use strict;
use warnings;
use Test::More;
use File::Temp qw(tempfile);
use PDL::LiteF;
use PDL::IO::Arrow qw(rarrow warrow rparquet wparquet);

my $cols = {
    ids    => long([10, 20, 30]),
    scores => double([1.25, 2.5, -3.75]),
};

my ($afh, $arrow_file) = tempfile('pdl_arrow_hdr_XXXXXX', SUFFIX => '.arrow', UNLINK => 1);
close $afh;
ok(warrow($cols, $arrow_file), 'warrow succeeded');

my $ra = rarrow($arrow_file);
for my $col (qw(ids scores)) {
    my $hdr = $ra->{$col}->hdr;
    is(ref($hdr), 'HASH', "rarrow $col has ->hdr hashref");
    is($hdr->{name}, $col, "rarrow $col ->hdr->{name}");
    is($hdr->{format}, 'arrow', "rarrow $col ->hdr->{format} is 'arrow'");
    is($hdr->{meta}{source}, $arrow_file, "rarrow $col ->hdr->{meta}{source}");
}

my ($pfh, $parquet_file) = tempfile('pdl_parquet_hdr_XXXXXX', SUFFIX => '.parquet', UNLINK => 1);
close $pfh;
ok(wparquet($cols, $parquet_file), 'wparquet succeeded');

my $rp = rparquet($parquet_file);
for my $col (qw(ids scores)) {
    my $hdr = $rp->{$col}->hdr;
    is(ref($hdr), 'HASH', "rparquet $col has ->hdr hashref");
    is($hdr->{name}, $col, "rparquet $col ->hdr->{name}");
    is($hdr->{format}, 'parquet', "rparquet $col ->hdr->{format} is 'parquet'");
    is($hdr->{meta}{source}, $parquet_file, "rparquet $col ->hdr->{meta}{source}");
}

done_testing();
