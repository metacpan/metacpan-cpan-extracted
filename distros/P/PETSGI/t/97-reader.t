use strict;
use warnings;
use Test::More;
use PETSGI::Reader qw(reader section preformatted reader_screen reader_menu);
use PETSGI::Target::X16;
use PETSGI::Target::X16::Reader;

my @routes;
my $route = sub { push @routes, { %{$_[0]} }; return 'route-' . @routes; };
my $doc = reader('Perl example', section('SYNOPSIS',
    preformatted("  my \$caseSensitive = \"Mixed\";\n" . ('x' x 45)),
    ('A paragraph for the reader.' x 4) x 7));
my $screen = reader_screen($doc, {}, $route, 'menu');
is $screen->{lines}[2], '  my $caseSensitive = "Mixed";', 'example keeps indentation and case';
is length($screen->{lines}[3]), 38, 'long code lines wrap';
is $screen->{lines}[4], 'xxxxxxx', 'continued code preserves the remainder';
ok grep($_->{p} && $_->{p} == 1, @routes), 'next requests the second screen';
ok grep(($_->{mode} // '') eq 'contents', @routes), 'contents is reachable';
is $screen->{cursor_menu}{items}[-1]{to}, 'menu', 'Back carries a caller-supplied destination';
my $prg = PETSGI::Target::X16::render($screen);
like $prg, qr/caseSensitive/, 'X16 PRG preserves the case of code';
ok length($prg) < 4096, 'reader page fits the current PRG budget';
{
    local $PETSGI::Reader::full_screen = 1;
    my $dense = reader('Dense page', section('Intro', preformatted(join "\n", ('X' x 78) x 56)));
    my $full = reader_screen($dense, {}, $route, 'menu');
    is scalar @{$full->{lines}}, 56, 'full screen has two headings and 54 body rows';
    is length($full->{lines}[55]), 78, 'bottom body row reaches column 78';
    my $data = PETSGI::Target::X16::Reader::asset($full);
    is length($data), 56*78, 'dense screen has separate display data';
    ok length(PETSGI::Target::X16::Reader::render($full, 'menu', 1)) < 4096,
        'asset-backed reader fits the executable page budget';
    my @choices = map { ["Row $_", "route-$_"] } 1 .. 55;
    my $menu = reader_menu('Links', \@choices, {}, $route, 'menu');
    is scalar @{$menu->{choices}}, 54, 'menu fits 54 selections before paging';
    ok $menu->{next}, 'selection 55 has a next page';
    my $tail = reader_menu('Links', \@choices, {i => 54}, $route, 'menu');
    is $tail->{choices}[0]{label}, 'Row 55', 'second page keeps the correct selection';
    is length(PETSGI::Target::X16::Reader::asset($menu)), 54*109,
        'large menu asset contains labels and their destinations';
}
done_testing;

