#!/usr/bin/env perl
use 5.010;
use strict;
use warnings;

# A small OTLP/gRPC collector. For each export call made under
# protocol => 'grpc' it prints one line to STDERR and answers as a gRPC
# server does: HTTP 200, with the outcome in a grpc-status trailer sent by
# Hyperman's $writer->close(\@trailers).
#
# gRPC is HTTP/2, and the exporter negotiates HTTP/2 only over TLS, so this
# runs with a certificate. README.md has the one-line openssl command:
#
#   plackup -s Hyperman --http2 1 --tls_cert cert.pem --tls_key key.pem \
#           -p 4317 example/grpc-collector.psgi
#
# The payload is not decoded. It is protobuf, and this distribution's encoder
# only writes. For readable spans use collector.psgi over OTLP/JSON. What this
# one shows is the gRPC side: the service paths, the frames, and how the
# exporter treats each status:
#
#   GRPC_STATUS=14 plackup ...   # UNAVAILABLE: the exporter retries
#   GRPC_STATUS=3  plackup ...   # INVALID_ARGUMENT: it drops and counts

use Punk::OpenTelemetry;
use Punk::OpenTelemetry::GRPC ();

my $STATUS = $ENV{GRPC_STATUS} // 0;
my %NAME = (0 => 'OK', 3 => 'INVALID_ARGUMENT', 8 => 'RESOURCE_EXHAUSTED',
            12 => 'UNIMPLEMENTED', 14 => 'UNAVAILABLE', 16 => 'UNAUTHENTICATED');

sub {
    my $env = shift;

    my $in = '';
    while ($env->{'psgi.input'}->read(my $chunk, 65536)) { $in .= $chunk }
    my ($msg, $compressed) = Punk::OpenTelemetry::GRPC::unframe($in);
    my ($service) = $env->{PATH_INFO} =~ m{\.(\w+Service)/Export\z};

    printf STDERR "%s %-15s %s %6s bytes%s  -> grpc-status %s%s\n",
        scalar(localtime), $service // $env->{PATH_INFO},
        $env->{SERVER_PROTOCOL},
        defined $msg ? length $msg : '(bad frame)',
        ($compressed ? ', gzip' : ''),
        $STATUS, ($NAME{$STATUS} ? " $NAME{$STATUS}" : '');

    my $ct = [ 'content-type' => 'application/grpc' ];
    # Something other than a gRPC call, plain HTTP/1.1 or a browser, gets
    # the gRPC answer for that: a Trailers-Only reply, status in the headers.
    return [ 200, [ @$ct, 'grpc-status' => 12, 'grpc-message' => 'not an OTLP export' ], [] ]
        unless $service && defined $msg;

    return sub {
        my $w = $_[0]->([ 200, $ct ]);
        # an empty Export*ServiceResponse: everything accepted, nothing partial
        $w->write(Punk::OpenTelemetry::GRPC::frame('')) unless $STATUS;
        $w->close([ 'grpc-status' => $STATUS,
                    ($STATUS ? ('grpc-message' => "answered $STATUS by the example collector") : ()) ]);
    };
};
