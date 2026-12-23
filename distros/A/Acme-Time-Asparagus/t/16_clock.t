use strict;
use warnings;
use Test::More;

use Acme::Time::Asparagus ();
use Acme::Time::Aubergine ();
use Acme::Time::DimSum    ();
use Acme::Time::Donut     ();

# Acme::Time::Clock reads any clock from its data file.

use Acme::Time::Clock ();

# How many hours a clock has, or 0 if it is not a clock.
sub nhours { my $h = eval { $_[0]->hours }; return ref $h ? scalar @$h : 0 }

{

    my $sushi = eval { Acme::Time::Clock->new('sushi') };
    ok( $sushi, 'new() finds the sushi clock' ) or diag $@;
    is( eval { $sushi->name },     'sushi',     'name' );
    is( eval { $sushi->title },    'The Original Sushi Clock', 'title' );
    is( eval { $sushi->function }, 'sushitime', 'function' );
    like( eval { $sushi->url } || '', qr{^https://www\.sushiclock\.com/}, 'url' );
    is_deeply(
        eval { $sushi->hours },
        [   'Ebi',     'Ika',  'Uni',  'Maguro', 'Kappa', 'Tamago',
            'Hamachi', 'Tekka', 'Saba', 'Ikura',  'Unagi', 'California Roll',
        ],
        'the twelve pieces of sushi, one o\'clock first'
    );

    # Changing the list we are handed does not change the clock.
    eval { push @{ $sushi->hours }, 'Wasabi' };
    is( nhours($sushi), 12, 'hours() hands out a copy' );

    is( eval { $sushi->time('5:38') },  'Tekka before Tamago', 'sushi 5:38' );
    is( eval { $sushi->time('12:00') }, 'California Roll',     'sushi noon' );
    is( eval { $sushi->time('0:00') },  'California Roll',     'sushi midnight' );
    is( eval { $sushi->time('3:15') },  'Uni past Uni',        'sushi 3:15' );
    is( eval { $sushi->time('19:45') }, 'Saba before Tekka',   'sushi 19:45' );
    is( eval { $sushi->untime('Tekka before Tamago') }, '5:40', 'sushi untime' );
    is( eval { $sushi->untime('california roll') },     '12:00', 'untime ignores case' );
    like( eval { $sushi->time } || '', qr/^[A-Z]/, 'no argument is the time now' );

    # The dim sum clock is a different clock.
    my $dimsum = eval { Acme::Time::Clock->new('dimsum') };
    is( eval { $dimsum->time('5:38') }, 'Fried Won Ton before Spring Roll', 'dimsum 5:38' );
    is( eval { $dimsum->function }, 'sushitime', 'dimsum still calls it sushitime' );

    # Each data file agrees with its module, every minute of the day.
    my %module = (
        asparagus => [ 'Acme::Time::Asparagus', \&Acme::Time::Asparagus::veggietime, \&Acme::Time::Asparagus::realtime ],
        aubergine => [ 'Acme::Time::Aubergine', \&Acme::Time::Aubergine::veggietime, \&Acme::Time::Aubergine::realtime ],
        dimsum    => [ 'Acme::Time::DimSum',    \&Acme::Time::DimSum::sushitime,     \&Acme::Time::DimSum::realtime ],
        donut     => [ 'Acme::Time::Donut',     \&Acme::Time::Donut::donuttime,      \&Acme::Time::Donut::realtime ],
    );
    for my $name ( sort keys %module ) {
        my ( $class, $there, $back ) = @{ $module{$name} };
        my $clock = eval { Acme::Time::Clock->new($name) };
        no strict 'refs';
        is_deeply( eval { $clock->hours }, ${"${class}::times"}, "$name.json has the same hours as $class" );
        my $bad = $clock ? 0 : 'no clock';
        for my $h ( $clock ? ( 0 .. 23 ) : () ) {
            for my $m ( 0 .. 59 ) {
                my $t      = sprintf '%d:%02d', $h, $m;
                my $phrase = eval { $clock->time($t) };
                my $time   = defined $phrase ? eval { $clock->untime($phrase) } : undef;
                $bad++ unless defined $time
                    && $phrase eq $there->($t)
                    && $time eq $back->($phrase);
            }
        }
        is( $bad, 0, "$name agrees with $class all day" );
    }

    # Errors blame the caller, as the modules do.
    ok( !eval { $sushi->time('25:00'); 1 }, 'a bad time croaks' );
    like( $@, qr/Hour '25' is out of range/, 'and says why' );
    like( $@, qr/ at \S*16_clock\.t line \d+/, 'and blames the caller' );
    ok( !eval { $sushi->untime('Ebi past Pork Bun'); 1 }, 'a dim sum phrase is not sushi' );
    like( $@, qr/Cannot understand 'Ebi past Pork Bun' as a time on this clock/, 'and says so' );
    like( $@, qr/ at \S*16_clock\.t line \d+/, 'and blames the caller' );

    ok( !eval { Acme::Time::Clock->new('turnip'); 1 }, 'an unknown clock croaks' );
    like( $@, qr/No clock named 'turnip'\. The clocks are: asparagus, aubergine, dimsum, donut, sushi/,
        'and lists the clocks' );
    like( $@, qr/ at \S*16_clock\.t line \d+/, 'and blames the caller' );
    for my $no ( undef, '', [] ) {
        ok( !eval { Acme::Time::Clock->new($no); 1 }, 'no name croaks' );
        like( $@, qr/new\(\) needs a clock name/, 'and says so' );
    }
    ok( !eval { Acme::Time::Clock->new('../etc/passwd'); 1 }, 'a path is not a clock name' );
    like( $@, qr/No clock named/, 'and is not looked for' );
}

# use Acme::Time::Clock 'name' exports that clock's function.
{

    ok( eval q{
        package Sushi::Eater;
        use Acme::Time::Clock 'sushi';
        sushitime('5:38') eq 'Tekka before Tamago' or die "wrong answer\n";
        1;
    }, 'use Acme::Time::Clock "sushi" exports sushitime' ) or diag $@;

    ok( eval q{
        package Two::Clocks;
        use Acme::Time::Clock qw(sushi donut);
        donuttime('12:00') eq 'Apple Turnover' or die "wrong answer\n";
        sushitime('12:00') eq 'California Roll' or die "wrong answer\n";
        1;
    }, 'two clocks with different functions' ) or diag $@;

    ok( !eval q{
        package Same::Name;
        use Acme::Time::Clock qw(sushi dimsum);
        1;
    }, 'two clocks that both want sushitime croak' );
    like( $@, qr/Clocks 'sushi' and 'dimsum' both export sushitime/, 'and say so' );

    ok( eval q{
        package Plain::Use;
        use Acme::Time::Clock;
        !defined &Plain::Use::sushitime or die "exported something\n";
        1;
    }, 'a plain use exports nothing' ) or diag $@;

    ok( !eval q{ package Typo; use Acme::Time::Clock 'sushy'; 1 }, 'importing an unknown clock croaks' );
    like( $@, qr/No clock named 'sushy'/, 'and says so' );
}

done_testing();
