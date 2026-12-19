use strict;
use warnings;
use Test::More;
use PETSGI::Reader qw(reader section preformatted deck_screen);
use PETSGI::Reader::Syntax ();
use PETSGI::Target::X16::Reader ();
my $highlight = \&PETSGI::Reader::Syntax::highlight;
my $perl = q{    my $x = 'Hello # not comment'; # comment};
my $pruns = $highlight->('perl', $perl);
is join('', map {$_->[1]} @$pruns), $perl, 'Perl characters remain exact';
ok grep($_->[0] eq 'keyword' && $_->[1] eq 'my', @$pruns), 'Perl keyword';
ok grep($_->[0] eq 'variable' && $_->[1] eq '$x', @$pruns), 'Perl variable';
ok grep($_->[0] eq 'string' && $_->[1] eq q{'Hello # not comment'}, @$pruns), 'quoted hash is not comment';
ok grep($_->[0] eq 'comment' && $_->[1] eq '# comment', @$pruns), 'Perl comment';
my $basic = q{10 PRINT CHR$(147);"HELLO"};
my $bruns = $highlight->('basic',$basic);
is join('',map {$_->[1]} @$bruns),$basic,'BASIC characters remain exact';
ok grep($_->[0] eq 'keyword' && $_->[1] eq 'CHR$',@$bruns),'BASIC function';
ok grep($_->[0] eq 'number' && $_->[1] eq '147',@$bruns),'BASIC number';
ok grep($_->[0] eq 'string' && $_->[1] eq '"HELLO"',@$bruns),'BASIC literal';
my $rows = PETSGI::Reader::Syntax::wrap($pruns, 9);
is join('',map {map {$_->[1]} @$_} @$rows),$perl,'wrapping preserves characters';
ok grep($_->[0] eq 'string',@{$rows->[2]}),'wrapped string retains role';
my $doc = reader('Talk',section('Code',preformatted($perl,language=>'perl'),
    preformatted($basic,language=>'basic'),preformatted('plain code')));
local $PETSGI::Reader::full_screen = 1;
my $page=deck_screen($doc,{s=>0},sub {'slide-0'});
for my $i (keys %{$page->{line_runs}}) {
    is join('', map {$_->[1]} @{$page->{line_runs}{$i}}), $page->{lines}[$i],
        "span text matches rendered row $i";
}
my $bytes=PETSGI::Target::X16::Reader::render($page,'slide-0',0);
like $bytes,qr/\xce\x8d 3,0/,'renderer emits cyan keyword COLOR';
like $bytes,qr/\xce\x8d 13,0/,'renderer emits green string COLOR';
like $bytes,qr/\xce\x8d 14,0/,'renderer emits light-blue variable COLOR';
like $bytes,qr/\xce\x8d 7,0/,'renderer emits yellow number COLOR';
ok length($bytes) <=4096,'color render fits PRG budget';
is_deeply(preformatted('code'),{code=>'code'},'old preformatted API unchanged');
done_testing;
