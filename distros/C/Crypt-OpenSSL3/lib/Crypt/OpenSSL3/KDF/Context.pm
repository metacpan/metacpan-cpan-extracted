package Crypt::OpenSSL3::KDF::Context;
$Crypt::OpenSSL3::KDF::Context::VERSION = '0.014';
use strict;
use warnings;

use Crypt::OpenSSL3;

1;

# ABSTRACT: A KDF instance

__END__

=pod

=encoding UTF-8

=head1 NAME

Crypt::OpenSSL3::KDF::Context - A KDF instance

=head1 VERSION

version 0.014

=head1 METHODS

=head2 new

=head2 derive

=head2 derive_SKey

=head2 dup

=head2 get_kdf

=head2 get_kdf_size

=head2 get_param

=head2 reset

=head2 set_SKey

=head2 set_params

=head1 AUTHOR

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2025 by Leon Timmermans.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

=cut
