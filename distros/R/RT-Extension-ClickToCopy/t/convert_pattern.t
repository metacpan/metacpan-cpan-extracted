use v5.20;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";

use RT::Extension::ClickToCopy;

my $class = 'RT::Extension::ClickToCopy';

my @supported = (
    [ qr/\bINC\d+\b/,          '\bINC\d+\b',          '' ],
    [ '\bINC\d+\b',            '\bINC\d+\b',          '' ],
    [ qr/inc\d+/i,             'inc\d+',              'i' ],
    [ qr/^a.b$/ms,             '^a.b$',               'ms' ],
    [ qr/\d+/a,                '\d+',                 '' ],
    [ qr/(?:INC|REQ)\d{5,}/,   '(?:INC|REQ)\d{5,}',   '' ],
    [ qr/(?<!x)(?<=y)a(?=b)/,  '(?<!x)(?<=y)a(?=b)',  '' ],
    [ qr/(?<number>\d+)(?!z)/, '(?<number>\d+)(?!z)', '' ],
    [ qr/C:\\Apps/,            'C:\\\\Apps',          '' ],
    [ qr/a\++/,                'a\++',                '' ],
    [ qr/[(?+*]+/,             '[(?+*]+',             '' ],
);

for my $case (@supported) {
    my ( $pattern, $source, $flags ) = @$case;
    my ( $got, $error ) = $class->ConvertPattern($pattern);
    is_deeply(
        $got,
        { source => $source, flags => $flags },
        "$pattern is supported"
    ) or diag $error;
}

my $inner       = qr/\d+/;
my @unsupported = (
    undef,         '',           'INC(', {},
    qr/a b/x,      qr/\AINC/,    qr/INC\z/,        qr/a\hb/,
    qr/\p{Lu}+/,   qr/\x{20AC}/, qr/[[:alpha:]]+/, qr/(?i)inc/,
    qr/INC$inner/, qr/(?>a+)b/,  qr/\d++/,         qr/a{2}+/,
);

# The /n modifier was added in perl 5.22.
push @unsupported, eval 'qr/(a)/n' if $] >= 5.022;

for my $pattern (@unsupported) {
    my $name = $pattern // 'undef';
    my ( $got, $error ) = $class->ConvertPattern($pattern);
    is( $got, undef, "$name is not supported" );
    ok( $error, "... with an error message" );
}

done_testing();
