package Vcardtidy::Test;

use strict;
use warnings;
use 5.028;

use Exporter qw(import);
use Path::Tiny;
use Sys::Cmd qw(run);

our @EXPORT_OK = qw(run_vcardtidy fixture fixture_path vcf normalise_vcard);

my $T    = path(__FILE__)->absolute->parent->parent->parent;
my $ROOT = $T->parent;

sub vcardtidy_command {
    if ( defined $ENV{VCARDTIDY_BIN} && length $ENV{VCARDTIDY_BIN} ) {
        return path( $ENV{VCARDTIDY_BIN} )->absolute;
    }

    my $generated = $T->child('vcardtidy');
    return $generated if $generated->is_file;

    return $ROOT->child( 'bin', 'vcardtidy' );
}

sub run_vcardtidy {
    my %args = @_;

    my @cmd = ( $^X, vcardtidy_command, @{ $args{args} // [] }, );

    my ( $stdout, $stderr, $exit );
    run(
        @cmd,
        {
            input    => $args{input} // '',
            encoding => 'UTF-8',
            dir      => "$ROOT",
            env      => $args{env} // {},
            out      => \$stdout,
            err      => \$stderr,
            exit     => \$exit,
        }
    );

    return {
        exit   => $exit,
        stdout => $stdout // '',
        stderr => $stderr // '',
    };
}

sub fixture_path {
    return $T->child( 'data', @_ );
}

sub fixture {
    my ($name) = @_;
    return fixture_path($name)->slurp_utf8;
}

sub vcf {
    return join( "\015\012", @_, '' );
}

sub normalise_vcard {
    my ($text) = @_;

    $text =~ s/^(REV:).*(\015?\012)/$1<TS>$2/mg;
    $text =~ s/^(PRODID:vcardtidy).*(\015?\012)/$1 <VERSION>$2/mg;

    return $text;
}

1;
