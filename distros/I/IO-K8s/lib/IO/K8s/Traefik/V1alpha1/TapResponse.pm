package IO::K8s::Traefik::V1alpha1::TapResponse;
# ABSTRACT: Response defines where and how the response records are sent.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s maxRecordBodySize   => Int, { minimum => -1 };
k8s path                => Str;
k8s recordBody          => Bool;
k8s rejectOnRecordError => Bool;
k8s requestHeaders      => [Str];
k8s service             => '+IO::K8s::Traefik::V1alpha1::Service';
k8s timeout             => IntOrStr, { pattern => "^([0-9]+(ns|us|\x{b5}s|ms|s|m|h)?)+\$" };








1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::Traefik::V1alpha1::TapResponse - Response defines where and how the response records are sent.

=head1 VERSION

version 1.114

=head2 maxRecordBodySize

MaxRecordBodySize defines the maximum number of body bytes in a record.
A larger body is cut in the record, which is flagged as truncated.
The recorded body is held in memory, so it bounds the memory used for the body.
It has no default, and must be set when recordBody is set.
A negative value means no limit.

=head2 path

Path defines the path of the requests sending the records to the service.
Default is `/`.

=head2 recordBody

RecordBody defines whether the body is part of the records.
Default is `false`.

=head2 rejectOnRecordError

RejectOnRecordError defines whether the record is sent before the data it describes is handed over:
the request record before the request reaches the backend,
and the response record before the response reaches the client.
When the record cannot be sent, the request is rejected with an Internal Server Error.
Default is `false`.

=head2 requestHeaders

RequestHeaders defines the request headers described in the records, along with the request line.
It allows a response record to be understood, and correlated, without the matching request record.

=head2 service

Service defines the reference to a Kubernetes Service the records are sent to.

=head2 timeout

Timeout defines the maximum duration allowed to send a record.
The value of timeout should be provided in seconds or as a valid duration format,
see https://pkg.go.dev/time#ParseDuration.
Default is `10s`.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/io-k8s-p5/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2018-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
