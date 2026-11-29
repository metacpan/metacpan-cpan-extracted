use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use Encode qw(decode_utf8);

# A girl of DokiDoki who transforms alone says her message, and CureHeart calls out to the user by
# name. Every field of getpwuid used to go to sprintf, also for the messages without the name,
# which warned "Redundant argument in sprintf" (#7). A user with no entry in /etc/passwd (the uid of the
# CI runner in the container) gave none, which warned "Missing argument in sprintf".

use Acme::PrettyCure;
use Acme::PrettyCure::Team;

my $user = Acme::PrettyCure::Team::user_name();

for my $girl (Acme::PrettyCure->girls('DokiDoki')) {
    my $output   = '';
    my $warnings = warns {
        open my $out, '>', \$output or die $!;
        local *STDOUT = $out;
        $girl->transform;
        close $out;
    };
    is($warnings, 0, ref($girl) . ' transforms alone without warnings');
    my $message = $girl->message;
    $message = sprintf $message, $user if $girl->isa('Acme::PrettyCure::Girl::CureHeart');
    like(decode_utf8($output), qr/\Q$message\E/, ref($girl) . ' says the message');
}

# A user with no entry in /etc/passwd (no name of the account): USER or LOGNAME, or someone.
{
    local $ENV{USER}    = 'kan';
    local $ENV{LOGNAME} = 'logname';
    is(Acme::PrettyCure::Team::user_name(undef), 'kan', 'no account: USER');
    delete local $ENV{USER};
    is(Acme::PrettyCure::Team::user_name(undef), 'logname', 'no account nor USER: LOGNAME');
    delete local $ENV{LOGNAME};
    local $ENV{USERNAME} = 'mana';
    is(Acme::PrettyCure::Team::user_name(undef), 'mana', 'nor LOGNAME: USERNAME (Windows)');
    delete local $ENV{USERNAME};
    is(Acme::PrettyCure::Team::user_name(undef), 'だれか', 'none of them: someone');
}
is(Acme::PrettyCure::Team::user_name('mana'), 'mana', 'the name of the account comes first');

done_testing;
