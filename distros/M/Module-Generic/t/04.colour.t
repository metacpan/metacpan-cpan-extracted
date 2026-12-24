#!perl
BEGIN
{
    use strict;
    use warnings;
    use open ':std' => 'utf8';
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Test::More;
    use Scalar::Util qw( weaken );
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

use strict;
use warnings;
use utf8;

BEGIN
{
    use_ok( 'Module::Generic' ) or BAIL_OUT( "Cannot load Module::Generic" );
};

my $m = Module::Generic->new(
    debug => $DEBUG,
    colour_open => "\{",
    colour_close => "\}",
    # ( $DEBUG ? ( force_tty => 1 ) : () ),
    force_tty => 1,
);

is(
    $m->colour_parse( "Hello {style => 'b', color => 'red'}red everyone! This is {style => 'u', color => 'rgb(255250250)'}embedded{/}{/} text..." ),
    "Hello \e[38;5;196;1m\e[38;2;255;0;0;1mred everyone! This is \e[38;5;231;4m\e[38;2;255;250;250;4membedded\e[m text...",
    "Inline style: Hello \e[38;5;196;1m\e[38;2;255;0;0;1mred everyone! This is \e[38;5;231;4m\e[38;2;255;250;250;4membedded\e[m text..."
);

is(
    $m->colour_parse( "And {style => 'i|b', color => light_red, bgcolor => white}light red on white{/} {style => 'blink', color => yellow}and yellow text{/} ?" ),
    "And \e[38;5;210;48;5;231;3;1m\e[38;2;255;128;128;48;2;255;255;255;3;1mlight red on white\e[m \e[38;5;226;5m\e[38;2;255;255;0;5mand yellow text\e[m ?",
    "Inline style: And \e[38;5;210;48;5;231;3;1m\e[38;2;255;128;128;48;2;255;255;255;3;1mlight red on white\e[m \e[38;5;226;5m\e[38;2;255;255;0;5mand yellow text\e[m ?",
);

is(
    $m->coloured( 'bold white on red', "Bold white text on red background" ),
    "\e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mBold white text on red background\e[m",
    "Coloured() style: \e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mBold white text on red background\e[m",
);

is(
    $m->colour_parse( "And {bold light white on red}light white\non red multi line{/} {underline green}underlined green text{/}" ),
    "And \e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mlight white\e[m
\e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mon red multi line\e[m \e[38;5;46;4m\e[38;2;0;255;0;4munderlined green text\e[m",
    "Inline with multi line: And \e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mlight white\e[m\\n\e[38;5;231;48;5;196;1m\e[38;2;255;255;255;48;2;255;0;0;1mon red multi line\e[m \e[38;5;46;4m\e[38;2;0;255;0;4munderlined green text\e[m",
);

is(
    $m->colour_parse( "Some {bold red on white}red on white. And {underline rgb( 0, 0, 255 )}underlined{/}{/} text..." ),
    "Some \e[38;5;196;48;5;231;1m\e[38;2;255;0;0;48;2;255;255;255;1mred on white. And \e[38;5;21;4m\e[38;2;0;0;255;4munderlined\e[m text...",
    "Inline style with rgb: Some \e[38;5;196;48;5;231;1m\e[38;2;255;0;0;48;2;255;255;255;1mred on white. And \e[38;5;21;4m\e[38;2;0;0;255;4munderlined\e[m text...",
);

is(
    $m->coloured( 'bold rgb(255, 0, 0) on white', "Some red on white text." ),
    "\e[38;5;196;48;5;231;1m\e[38;2;255;0;0;48;2;255;255;255;1mSome red on white text.\e[m",
    "Coloured() style with rgb: \e[38;5;196;48;5;231;1m\e[38;2;255;0;0;48;2;255;255;255;1mSome red on white text.\e[m",
);

is(
    $m->coloured( 'bold rgb(255, 0, 0, 0.5) on white', "Some red on white text with 50% alpha." ),
    "\e[38;5;210;48;5;231;1m\e[38;2;255;128;128;48;2;255;255;255;1mSome red on white text with 50% alpha.\e[m",
    "Coloured() style with rgba: \e[38;5;210;48;5;231;1m\e[38;2;255;128;128;48;2;255;255;255;1mSome red on white text with 50% alpha.\e[m",
);

$m->colour_open( '<' );
$m->colour_close( '>' );
is(
    $m->colour_parse( "Regular <something here>phrase</>" ),
    'Regular phrase',
    'Unknown style parameter -> no change',
);

# NOTE: Literal braces/angles
subtest 'Literal braces/angles' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}' );
    is( $m->colour_parse('1 + { 2 } = 3'), '1 + { 2 } = 3', 'curly braces literal' );
    is( $m->colour_parse('XML <tag attr="x"> y </tag>'), 'XML <tag attr="x"> y </tag>', 'angles literal' );
    is( $m->colour_parse('just {/} slashes'), 'just {/} slashes', 'looks like close but no open' );
};

# NOTE: Mixed delimiters remain literal
subtest 'Mixed delimiters remain literal' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    my $out = $m->colour_parse('{bold red}A <underline green>B</> C{/}');
    is( $out, "\e[38;5;196;1m\e[38;2;255;0;0;1mA <underline green>B</> C\e[m", 'angle tags remain literal inside braces' );

    $m->colour_open('<'); $m->colour_close('>');
    $out = $m->colour_parse('<underline green>A {bold red}B{/} C</>');
    is( $out, "\e[38;5;46;4m\e[38;2;0;255;0;4mA {bold red}B{/} C\e[m", 'brace tags remain literal inside angles' );
};

# NOTE: Non-TTY strips formatting
subtest 'Non-TTY strips formatting' => sub
{
    {
        package Local::NoTTY;
        our @ISA = ('Module::Generic');
    }
    my $m = Local::NoTTY->new(
        debug => $DEBUG,
        colour_open => '{',
        colour_close => '}',
        # We force it to believe it is NOT in a tty.
        force_tty => 0,
    );
    is( $m->colour_parse('{bold red}plain{/} text'), 'plain text', 'no tty → keep only content' );
};

# NOTE: Whitespace and case variants
subtest 'Whitespace and case variants' => sub
{
    my $m = Module::Generic->new( debug => 0, colour_open => '{', colour_close => '}', force_tty => 1 );
    is(
        $m->colour_parse('{  LIGHT   Red   on  White }X{/}'),
        '{  LIGHT   Red   on  White }X{/}',
        'leading whitespace not tolerated'
    );
    like(
        $m->colour_parse('{LIGHT   Red   on  White }X{/}'),
        qr/\e\[.*?mX\e\[m/s,
        'whitespace and case tolerated'
    );
    like(
        $m->colour_parse('{underline rgb( 0 , 0 , 255 )}B{/}'),
        qr/\e\[.*?mB\e\[m/s,
        'rgb with spaces'
    );
    like(
        $m->colour_parse('{bold rgba(255,0,0,0.3)}R{/}'),
        qr/\e\[.*?mR\e\[m/s,
        'rgba accepted'
    );
};

# NOTE: rgb/rgba bounds
subtest 'rgb/rgba bounds' => sub
{
    my $m = Module::Generic->new(
        debug => $DEBUG,
        colour_open => '{',
        colour_close => '}',
        force_tty => 1,
    );
    # Out-of-range values must not generate an ANSI sequence.
    is(
        $m->colour_parse('{bold rgb(300, -1, 260)}X{/}'),
        'X',
        'out-of-range rgb -> unformatted content'
    );
};

# NOTE: Custom delimiters only
subtest 'Custom delimiters only' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '[[', colour_close => ']]', force_tty => 1 );
    like( $m->colour_parse('[[bold red]]X[[/]]'), qr/\e\[.*?mX\e\[m/s, 'custom delimiters work' );
};

# NOTE: Unicode content
subtest 'Unicode content' => sub
{
    my $m = Module::Generic->new( debug => 0, colour_open => '{', colour_close => '}', force_tty => 1 );
    like(
        $m->colour_parse('{bold red}café 😊{/}'),
        qr/\e\[.*?mcafé 😊\e\[m/s,
        'unicode kept'
    );
};

# NOTE: Unbalanced nested tags
subtest 'Unbalanced nested tags' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    is(
        $m->colour_parse('{bold red}outer {underline green}inner{/'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mouter \e[38;5;46;4m\e[38;2;0;255;0;4minner{/\e[m",
        # '{bold red}outer {underline green}inner{/',
        'unclosed nested scope is safely reset; incomplete closer remains literal'
    );
    is(
        $m->colour_parse('{bold red}outer {/} inner{/}'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mouter \e[m inner{/}",
        'stray closing remains literal'
    );
};

# NOTE: Empty parameters
subtest 'Empty parameters' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}' );
    is( $m->colour_parse('{}empty params{/}'), '{}empty params{/}', 'empty parameters treated as literal' );
    is( $m->colour_parse('{  }spaces only{/}'), '{  }spaces only{/}', 'spaces in parameters treated as literal' );
};

# NOTE: Adjacent tags
subtest 'Adjacent tags' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    like(
        $m->colour_parse('{bold red}A{/}{underline green}B{/}'),
        qr/\e\[.*?mA\e\[m.*?\e\[.*?mB\e\[m/s,
        'adjacent tags processed separately'
    );
};

# NOTE: Malformed tags
subtest 'Malformed tags' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    is(
        $m->colour_parse('{bold red}missing close'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mmissing close\e[m",
        'unclosed tag processed anyway'
    );
    is(
        $m->colour_parse('{/}stray close'),
        '{/}stray close',
        'stray closing tag treated as literal'
    );
    is(
        $m->colour_parse('{bold red}{/}empty tag{/}'),
        "empty tag{/}",
        'empty scope produces no ANSI and stray closing remains literal'
    );
    is( $m->colour_parse('{in valid}text{/}'), 'text', 'invalid params are ignored' );
};

# NOTE: Deep recursion
subtest 'Deep recursion' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    my $deep = '{bold red}' . ( '{underline green}' x 5 ) . 'deep' . ( '{/}' x 5 ) . '{/}';
    is(
        $m->colour_parse( $deep ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1m\e[38;5;46;4m\e[38;2;0;255;0;4m\e[38;5;46;4m\e[38;2;0;255;0;4m\e[38;5;46;4m\e[38;2;0;255;0;4m\e[38;5;46;4m\e[38;2;0;255;0;4m\e[38;5;46;4m\e[38;2;0;255;0;4mdeep\e[m",
        'deep nesting up to limit works'
    );
    my $too_deep = '{bold red}' . ( '{underline green}' x 10 ) . 'too deep' . ( '{/}' x 10 ) . '{/}';
    is(
        $m->colour_parse( $too_deep ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1m" . ( "\e[38;5;46;4m\e[38;2;0;255;0;4m" x 9 ) . "{underline green}too deep{/}\e[m",
        'excessive nesting returns literal'
    );
};

# NOTE: Custom delimiter edge cases
subtest 'Custom delimiter edge cases' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '[[', colour_close => ']]', force_tty => 1 );
    is(
        $m->colour_parse('[[bold red]]text{ x: 1 }[[/]]'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mtext{ x: 1 }\e[m",
        'custom delimiters work'
    );
    is(
        $m->colour_parse('[[[/]]stray close'),
        '[[[/]]stray close',
        'stray custom closing tag treated as literal'
    );
};

# NOTE: Curly braces in content
subtest 'Curly braces in content' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    is(
        $m->colour_parse('{bold red}code { x: 1 } here{/}'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mcode { x: 1 } here\e[m",
        'curly braces in content preserved'
    );
    is(
        $m->colour_parse('{bold red}nested {underline green}{ x: 1 }{/} here{/}'),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mnested \e[38;5;46;4m\e[38;2;0;255;0;4m{ x: 1 }\e[m\e[38;5;196;1m\e[38;2;255;0;0;1m here\e[m",
        'curly braces in nested content preserved'
    );
    is(
        $m->colour_parse('code ${variable} here'),
        'code ${variable} here',
        'curly braces with $ prefix preserved'
    );
};

# NOTE: Complex mixed content
subtest 'Complex mixed content' => sub
{
    my $m = Module::Generic->new( debug => $DEBUG, colour_open => '{', colour_close => '}', force_tty => 1 );
    is(
        $m->colour_parse('Start {bold red}red { x: {underline green}green{/} } end{/}'),
        "Start \e[38;5;196;1m\e[38;2;255;0;0;1mred { x: \e[38;5;46;4m\e[38;2;0;255;0;4mgreen\e[m\e[38;5;196;1m\e[38;2;255;0;0;1m } end\e[m",
        'curly braces with nested formatting'
    );
};


# Helper: no ANSI anywhere
sub no_ansi { unlike( $_[0], qr/\e\[/, $_[1] ) }
# Helper: has ANSI
sub has_ansi { like( $_[0], qr/\e\[/, $_[1] ) }

# Force TTY so colour is applied when allowed
$m = Module::Generic->new(
  debug        => $DEBUG,
  colour_open  => '{',
  colour_close => '}',
  force_tty    => 1,
);

# NOTE: Benign hash-like values pass
subtest 'Benign hash-like values pass' => sub
{
    has_ansi(
        $m->colour_parse( "{style => 'bold', color => 'red'}X{/}" ),
        'simple quoted values'
    );

    has_ansi(
        $m->colour_parse( "{style => 'bold|underline', color => 'light blue'}X{/}" ),
        'pipe style lists, space in colour name'
    );

    has_ansi(
        $m->colour_parse( '{color => "rgb(0,128,255)"}X{/}' ),
        'rgb() double-quoted'
    );

    has_ansi(
        $m->colour_parse( "{color => 'rgba(255,0,0,0.5)'}X{/}" ),
        'rgba() accepted'
    );

    has_ansi(
        $m->colour_parse( "{fg_color => 'red', bg_color => 'white'}X{/}" ),
        'aliases accepted as plain scalars'
    );
};

# NOTE: Rejection of non-literal parameter syntax
subtest 'Rejection of non-literal parameter syntax' => sub
{
    # Semicolons are not part of the key-value grammar.
    no_ansi(
        $m->colour_parse( "{style => 'bold'; color => 'red'}X{/}" ),
        'semicolon => reject'
    );

    # dollar sigil $
    no_ansi(
        $m->colour_parse(q({style => $ENV{HOME}}X{/}) ),
        'sigil => reject'
    );

    # backticks `
    no_ansi(
        $m->colour_parse(q({style => `uname`}X{/}) ),
        'backticks => reject'
    );

    # braces { } in value
    no_ansi(
        $m->colour_parse("{style => 'bold', color => q{red}}X{/}" ),
        'braces => reject'
    );

    # square brackets []
    no_ansi(
        $m->colour_parse( "{style => [ 'bold' ]}X{/}" ),
        'brackets => reject'
    );

    # colon :
    no_ansi(
        $m->colour_parse( "{style: 'bold'}X{/}" ),
        'colon => reject'
    );

    # A line break is not part of a tag header.
    no_ansi(
        $m->colour_parse( "{style => 'bold'\n, color => 'red'}X{/}" ),
        'newline => reject'
    );
};

# NOTE: Dangerous function-like values (only letters + parens) MUST be rejected
subtest 'Dangerous function-like values (only letters + parens) MUST be rejected' => sub
{
    # Function calls are not literal values. These tests must produce no ANSI.

    no_ansi(
        $m->colour_parse( "{style => qx(ls)}X{/}" ),
        'qx(...) must be rejected'
    );

    no_ansi(
        $m->colour_parse( "{style => system('ls')}X{/}" ),
        'system(...) must be rejected even with quoted arguments'
    );

    no_ansi(
        $m->colour_parse( "{style => eval('1+1')}X{/}" ),
        'eval(...) must be rejected'
    );

    no_ansi(
        $m->colour_parse( "{style => require(Moose)}X{/}" ),
        'require(...) must be rejected'
    );

    no_ansi(
        $m->colour_parse( "{style => use(Moose)}X{/}" ),
        'use(...) must be rejected'
    );

    no_ansi(
        $m->colour_parse( "{style => do('file')}X{/}" ),
        'do(...) must be rejected'
    );

    no_ansi(
        $m->colour_parse( "{ style => open(F,'/etc/passwd')}X{/}" ),
        'open(...) must be rejected'
    );
};

# NOTE: Malformed or odd but harmless things
subtest 'Malformed or odd but harmless things' => sub
{
    no_ansi(
        $m->colour_parse( "{style => 'bold}X{/}" ),
        'unclosed quote => no format'
    );

    no_ansi(
        $m->colour_parse( "{style => bold\"}X{/}" ),
        'bad quoting => no format'
    );

    no_ansi(
        $m->colour_parse( "{bogus => 'bold'}X{/}" ),
        'unknown key still ok to ignore later, but ensure no crash (may format if you accept unknown keys; allow either way)'
    );
};

# NOTE: Literal values and style lists
subtest 'Literal values and style lists' => sub
{
    no_ansi(
        $m->colour_parse( "{style => 'b-old'}X{/}" ),
        'dash in value ok, but value is unsupported'
    );

    has_ansi(
        $m->colour_parse( "{style => 'bold|italic|underline'}X{/}" ),
        'multi-style pipe list ok'
    );

    has_ansi(
        $m->colour_parse( "{color => 'light-blue'}X{/}" ),
        'light-blue ok if your mapper tolerates it'
    );
};

# NOTE: Very long but benign values
subtest 'Very long but benign values' => sub
{
    my $long = "{style => '" . ( "bold|" x 50 ) . "italic'}X{/}";
    has_ansi(
        $m->colour_parse( $long ),
        'long list still ok (consider an optional size cap)'
    );
};

# NOTE: Edge cases
subtest 'Edge cases' => sub
{
    is(
        $m->colour_parse( '{bold red}valid{in valid}text{/}' ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mvalidtext\e[m",
        'mixed valid and invalid tags' 
    );

    is(
        $m->colour_parse( '{bold red}code ${var with spaces} here{/}' ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mcode \${var with spaces} here\e[m",
        'Perl variable with spaces'
    );

    my $long = '{bold red}' . 'text ' x 1000 . '{/}';
    is(
        $m->colour_parse( $long ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1m" . 'text ' x 1000 . "\e[m",
        'long string with tags'
    );

    is(
        $m->colour_parse( '{bold red}outer {underline green}inner' ),
        "\e[38;5;196;1m\e[38;2;255;0;0;1mouter \e[38;5;46;4m\e[38;2;0;255;0;4minner\e[m",
        'nested tags with missing closes'
    );

    $m->colour_open( '[[' );
    $m->colour_close( ']]' );
    is(
        $m->colour_parse( '[[in valid]]text[[/]]' ),
        'text',
        'invalid params with custom delimiters'
    );
};

# NOTE: Scope restoration, depth and multiline output
subtest 'Scope restoration, depth and multiline output' => sub
{
    my $m = Module::Generic->new( force_tty => 1, colour_open => '{', colour_close => '}' );
    my $red = "\e[38;5;196;1m\e[38;2;255;0;0;1m";
    my $green = "\e[38;5;46;4m\e[38;2;0;255;0;4m";
    my $normal = "\e[m";
    is( $m->colour_parse('{bold red}A{underline green}B{/}C{/}D'), $red . 'A' . $green . 'B' . $normal . $red . 'C' . $normal . 'D', 'parent colour and style restored' );
    is( $m->colour_parse('{bold red}A{underline}B{/}C{/}'), $red . "A\e[4mB" . $normal . $red . 'C' . $normal, 'style-only child retains parent colour' );
    is( $m->colour_parse("{bold red}A\n\nB\n{/}\n"), $red . 'A' . $normal . "\n\n" . $red . 'B' . $normal . "\n\n", 'empty lines and trailing newlines preserved' );
    is( $m->colour_parse( '{bold red}A', 'B{/}' ), $red . 'AB' . $normal, 'list of strings concatenated' );
    is( $m->colour_parse( '{bold red}X{/}{underline green}Y{/}' x 50 ), ( $red . 'X' . $normal . $green . 'Y' . $normal ) x 50, 'sequential scopes do not consume nesting depth' );
    is( $m->colour_parse( '{bold red}X{/}' x 100 ), $red . ( 'X' x 100 ) . $normal, 'identical adjacent scopes do not emit redundant resets' );
    $m->colour_max_depth(2);
    is( $m->colour_parse('{bold red}A{underline green}B{blue}C{/}D{/}E{/}{underline green}F{/}'),
        $red . 'A' . $green . 'B{blue}C{/}D' . $normal . $red . 'E' . $normal . $green . 'F' . $normal, 'overflow subtree is literal; parsing resumes after it' );
    $m->colour_max_depth(0);
    is( $m->colour_parse('{bold red}X{/}'), '{bold red}X{/}', 'zero depth preserves all tags' );
    $m->colour_max_depth(10);
    $m->force_tty(0);
    is( $m->colour_parse("{bold red}A{underline green}B{/}C{/}\n{blue}D{/}{/}"), "ABC\nD{/}", 'non-TTY nested scopes do not generate any ANSI' );
    is( $m->colour_parse('{bold red}A{in valid}B{/}C{/}'), 'ABC', 'invalid colour scope is transparent in non-TTY mode' );
    is( $m->colour_parse('{bold red}A'), 'A', 'unclosed non-TTY scope has no ANSI' );
};

# NOTE: Delimiter selection and literal syntax
subtest 'Delimiter selection and literal syntax' => sub
{
    my $m = Module::Generic->new( force_tty => 1 );
    my $red = "\e[38;5;196m\e[38;2;255;0;0m";
    my $normal = "\e[m";
    my $var = '$' . '{var}';
    is( $m->colour_parse( $var . q( <color => 'red'>X</>{green}Y{/}) ), $var . ' ' . $red . 'X' . $normal . '{green}Y{/}', 'default angle pair, fat comma and dollar prefix' );
    is( $m->colour_parse('{red}X{/}<green>Y</>'), $red . 'X' . $normal . '<green>Y</>', 'first complete pair stays selected at top level' );
    is( $m->colour_parse('{red}'), '', 'empty unclosed scope emits no ANSI' );
    is( $m->colour_parse('prefix {red'), 'prefix {red', 'incomplete opening header is literal' );
    is( $m->colour_parse('{red}X{/}{/}{/}'), $red . 'X' . $normal . '{/}{/}', 'every stray closer preserved' );
    $m->colour_open('[[');
    $m->colour_close(']]');
    is( $m->colour_parse(q($[[red]] [[red]]X[[/]] {/})), '$[[red]] ' . $red . 'X' . $normal . ' {/}', 'custom multi-character delimiter is literal after a dollar sign' );
    $m->colour_open('(*');
    $m->colour_close('*)');
    is( $m->colour_parse('(*red*)X(*/ *)'), $red . 'X(*/ *)' . $normal, 'regex metacharacters and incomplete closers remain literal' );
    is( $m->colour_parse('(*red*)X(*/ *) (*/' . '*)'), $red . 'X(*/ *) ' . $normal, 'custom metacharacter closing tag' );
};

# NOTE: Literal parameters never execute Perl
subtest 'Literal parameters never execute Perl' => sub
{
    my $m = Module::Generic->new( force_tty => 1, colour_open => '{', colour_close => '}' );
    my $called = 0;
    no warnings 'redefine', 'once';
    local *Module::Generic::_colour_test_probe = sub { $called++; return('bold'); };
    my $input = '{style => _colour_test_probe()}X{/}';
    is( $m->colour_parse( $input ), $input, 'function call is retained literally' );
    is( $called, 0, 'no Perl function executed' );
    $m->force_tty(0);
    is( $m->colour_parse( $input ), $input, 'function call stays literal without a TTY' );
    is( $called, 0, 'no Perl function executed without a TTY' );
    $m->force_tty(1);
    is( $m->colour_parse("{style => 'bold', color => 'red', bogus}X{/}"), "{style => 'bold', color => 'red', bogus}X{/}", 'incomplete pair rejects the entire header' );
    is( $m->colour_parse("{style => 'bold', color => 'red', }X{/}"), "\e[38;5;196;1m\e[38;2;255;0;0;1mX\e[m", 'optional trailing comma accepted' );
};

# NOTE: Shared colour and style formatting
subtest 'Shared colour and style formatting' => sub
{
    my $m = Module::Generic->new( force_tty => 1 );
    my $reset = "\e[m";
    is( $m->colour_parse('{bold red underline}X{/}'), "\e[38;5;196;1;4m\e[38;2;255;0;0;1;4mX$reset", 'both leading and trailing styles retained' );
    is( $m->colour_parse('{faint}X{/}'), "\e[2mX$reset", 'faint style available without a colour' );
    is( $m->colour_parse('{rgba(255,0,0,0)}X{/}'), "\e[38;5;231m\e[38;2;255;255;255mX$reset", 'zero opacity is transparent against white' );
    is( $m->colour_parse('{rgba(255,0,0,0) on rgb(0,0,255)}X{/}'), "\e[38;5;21;48;5;21m\e[38;2;0;0;255;48;2;0;0;255mX$reset", 'zero opacity blends against an explicit RGB background' );
    is( $m->colour_parse('{rgba(0,0,0,0.25)}X{/}'), "\e[38;5;250m\e[38;2;191;191;191mX$reset", 'opacity is not rounded to one decimal place' );
    is( $m->colour_parse('{rgb(300,0,0)}X{/}'), 'X', 'RGB above 255 is rejected' );
    is( $m->colour_parse('{rgba(255,0,0,1.1)}X{/}'), 'X', 'opacity above one is rejected' );
    is( $m->colour_parse('{rgb(128,128,128)}X{/}'), "\e[38;5;244m\e[38;2;128;128;128mX$reset", 'indexed terminal palette uses grey ramp' );
    is( $m->colour_parse('{light goldenrod yellow}X{/}'), "\e[38;5;230m\e[38;2;250;250;210mX$reset", 'multiword named colour' );
    my $text = "x\n\n";
    my $opts = { text => $text, style => 'bold', color => 'red' };
    my $expected = "\e[38;5;196;1m\e[38;2;255;0;0;1mx$reset\n\n";
    is( $m->colour_format( $opts ), $expected, 'direct formatter preserves trailing newlines' );
    is( $m->coloured( 'bold red', $text ), $expected, 'coloured shares the same rendering' );
    is( $m->colour_parse( '{bold red}' . $text . '{/}' ), $expected, 'parser shares the same rendering' );
    is_deeply( $opts, { text => $text, style => 'bold', color => 'red' }, 'direct formatting leaves caller options unchanged' );
};

# NOTE: Parser does not retain its invocant
subtest 'Parser does not retain its invocant' => sub
{
    my $m = Module::Generic->new( force_tty => 1 );
    my $weak = $m;
    weaken( $weak );
    $m->colour_parse('{red}text{/}');
    undef( $m );
    ok( !defined( $weak ), 'no self-referential closure retains the invocant' );
};

done_testing();

__END__
