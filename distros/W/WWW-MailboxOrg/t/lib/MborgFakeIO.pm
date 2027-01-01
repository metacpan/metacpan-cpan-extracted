package MborgFakeIO;

# Vorlader fuer t/07-mborg.t: der echte WWW::MailboxOrg-Client von bin/mborg
# bekommt ein Fake-Backend, das jeden Aufruf in $ENV{MBORG_CALL_LOG} festhaelt.

use strict;
use warnings;

use WWW::MailboxOrg;
use WWW::MailboxOrg::MockIO;

{
    package MborgFakeIO::IO;
    use Moo;
    extends 'WWW::MailboxOrg::MockIO';

    around call => sub {
        my ( $orig, $self, $req ) = @_;
        if ( open my $fh, '>>', $ENV{MBORG_CALL_LOG} ) {
            print {$fh} $req->method, "\n";
            close $fh;
        }
        return $self->$orig($req);
    };
}

my $orig_new = \&WWW::MailboxOrg::new;
no warnings 'redefine';
*WWW::MailboxOrg::new = sub {
    my ( $class, %args ) = @_;
    my $io = MborgFakeIO::IO->new;
    $io->add_response( auth => { session => 'fake-session' } );
    $io->add_response( 'account.list' => { _error => { code => -1, message => 'boom' } } )
        if $ENV{MBORG_FAIL};
    return $class->$orig_new( %args, io => $io );
};

1;
