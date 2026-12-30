package IO::K8s::PrometheusOperator::V1alpha1::Matcher;
# ABSTRACT: Matcher defines how to match on alert's labels.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s matchType => Str, { enum => ['!=','=','=~','!~'] };
k8s name      => Str, { required => 'schema' };
k8s regex     => Bool;
k8s value     => Str;





1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::Matcher - Matcher defines how to match on alert's labels.

=head1 VERSION

version 1.114

=head2 matchType

matchType defines the match operation available with AlertManager >= v0.22.0.
Takes precedence over Regex (deprecated) if non-empty.
Valid values: "=" (equality), "!=" (inequality), "=~" (regex match), "!~" (regex non-match).

=head2 name

name defines the label to match.
This specifies which alert label should be evaluated.

=head2 regex

regex defines whether to match on equality (false) or regular-expression (true).
Deprecated: for AlertManager >= v0.22.0, `matchType` should be used instead.

=head2 value

value defines the label value to match.
This is the expected value for the specified label.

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
