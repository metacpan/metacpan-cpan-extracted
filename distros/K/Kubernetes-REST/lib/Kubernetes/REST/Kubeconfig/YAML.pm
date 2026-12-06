package Kubernetes::REST::Kubeconfig::YAML;
our $VERSION = '1.114';
# ABSTRACT: The YAML reader for kubeconfig files and exec credential output
use strict;
use warnings;
use Encode ();
use YAML::PP;
use YAML::PP::Schema;


# Shared by Kubernetes::REST::Kubeconfig and Kubernetes::REST::AuthExec (k88):
# both read a client-go configuration format, both used to go through
# libyaml, and both must keep every plain scalar the text that was written.
# YAML::PP's default schema would not: an unquoted 1.0 comes back as "1",
# 0644 as "644", and an account id like 012345678901 in an exec plugin's args
# or env as 12345678901. So only true and false resolve to booleans and ~,
# null and an empty value to undef - what libyaml resolved. The YAML 1.1
# boolean forms (no, off, ...) are left to the caller, field by field: made
# schema-wide they would turn every string "no" or "on" into a boolean.

sub parser {
    my ($self) = @_;


    my $schema = YAML::PP::Schema->new( boolean => 'perl' );
    $schema->add_resolver(
        tag   => 'tag:yaml.org,2002:null',
        match => [ equals => $_ => undef ],
    ) for '', '~', 'null';
    $schema->add_resolver(
        tag   => 'tag:yaml.org,2002:bool',
        match => [ equals => true => $schema->true ],
    );
    $schema->add_resolver(
        tag   => 'tag:yaml.org,2002:bool',
        match => [ equals => false => $schema->false ],
    );
    $schema->load_subschemas('Failsafe');
    # A repeated key keeps its last value, as libyaml and go-yaml v2 (under
    # client-go's non-strict decode) keep it, instead of being refused.
    return YAML::PP->new( schema => $schema, duplicate_keys => 1 );
}

# The first YAML document in $bytes - the one client-go reads: go-yaml v2's
# Unmarshal decodes the first document and never looks at the rest. The
# bytes are decoded as UTF-8, strictly, and a byte order mark is dropped.
# Returns undef and the document (undef for an empty one), or the reason it
# could not be read, for the caller's own croak: 'is not UTF-8' or 'is not
# valid YAML' with the line and column. Never the text there - in a
# kubeconfig or a credential it can be a token or a key - which is why
# YAML::PP's own message is not passed on: it quotes the offending line.
sub first_document {
    my ($self, $bytes) = @_;


    my $text = eval { Encode::decode( 'UTF-8', $bytes, Encode::FB_CROAK | Encode::LEAVE_SRC ) };
    return 'is not UTF-8' unless defined $text;
    $text =~ s/\A\x{FEFF}//;

    my @docs;
    return ( undef, $docs[0] ) if eval { @docs = $self->parser->load_string($text); 1 };

    my ( $line )   = "$@" =~ /^Line\s*:\s*(\d+)/m;
    my ( $column ) = "$@" =~ /^Column\s*:\s*(\d+)/m;
    return 'is not valid YAML'
        .( defined $line ? ' at line '.$line.( defined $column ? ', column '.$column : '' ) : '' );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::Kubeconfig::YAML - The YAML reader for kubeconfig files and exec credential output

=head1 VERSION

version 1.114

=head1 SYNOPSIS

    use Kubernetes::REST::Kubeconfig::YAML;

    my $class = 'Kubernetes::REST::Kubeconfig::YAML';
    my ($error, $config) = $class->first_document($bytes);
    die 'config ' . $error if defined $error;

=head1 DESCRIPTION

The YAML reader behind L<Kubernetes::REST::Kubeconfig> and
L<Kubernetes::REST::AuthExec>: a kubeconfig file and the output of an exec
credential plugin are read through it. It is an internal helper, not a
public interface - nothing outside this distribution should call it, and its
shape may change between releases. It is documented so that what those two
modules promise about parsing can be traced to one place.

It has a schema of its own because the default one of L<YAML::PP> reads more
than a kubeconfig means. Only C<true> and C<false> resolve to booleans, and
only C<~>, C<null> and an empty value to C<undef>. Every other plain scalar
stays exactly the text that was written, as it did with L<YAML::XS>: C<1.0>
is not rewritten to C<1>, C<0644> is not rewritten to C<644>, and an account
id such as C<012345678901> in the C<args> of an exec plugin keeps its leading
zero. The YAML 1.1 boolean spellings (C<yes>, C<no>, C<on>, C<off>, ...) are
deliberately not resolved here: applied to every scalar they would turn each
string C<no> or C<on> - a name, an argument - into a boolean. The caller reads
them in the few fields that are booleans, see
L<Kubernetes::REST::Kubeconfig/HOW THE FILE IS READ>.

A kubeconfig and a credential can hold tokens and private keys, so the
reader never quotes the content it was given. A failure is reported as a short
reason with, where there is one, the position in the text; the message of
L<YAML::PP> itself repeats the offending line and is not passed on.

=head2 parser

    my $yaml = Kubernetes::REST::Kubeconfig::YAML->parser;

Returns a new L<YAML::PP> object configured with the restricted schema
described above. A key that appears twice keeps its last value, as it does for
C<kubectl>, instead of being refused. Every call builds a fresh object.

=head2 first_document

    my ($error, $document) = Kubernetes::REST::Kubeconfig::YAML->first_document($bytes);

Reads the first YAML document out of C<$bytes>, the raw bytes of a file or of
a plugin's output. Only the first document is returned, as C<client-go> uses only
the first; a further document is not looked at for its content, but the whole
text is parsed, so it must still be valid YAML. The bytes are decoded as strict UTF-8 and a leading byte order mark is
removed first.

Returns two values. On success the first is C<undef> and the second is the
document - C<undef> as well when the input was empty. On failure it returns
only the reason, a string for the caller to put into its own C<croak>:

=over

=item * C<is not UTF-8>

=item * C<is not valid YAML>, followed by C< at line N, column M> when
L<YAML::PP> reported a position

=back

The reason never contains any of the text that was read.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST::Kubeconfig> - Reads kubeconfig files through it

=item * L<Kubernetes::REST::AuthExec> - Reads exec credential output through it

=item * L<YAML::PP> - The parser underneath

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/kubernetes-rest/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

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

This software is Copyright (c) 2019-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
