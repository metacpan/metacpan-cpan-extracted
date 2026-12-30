package IO::K8s::PrometheusOperator::V1alpha1::SlackConfirmationField;
# ABSTRACT: confirm defines an optional confirmation dialog that appears before the action is executed.
our $VERSION = '1.114';
use IO::K8s::Resource;

k8s dismissText => Str;
k8s okText      => Str;
k8s text        => Str, { required => 'schema' };
k8s title       => Str;





1;

__END__

=pod

=encoding UTF-8

=head1 NAME

IO::K8s::PrometheusOperator::V1alpha1::SlackConfirmationField - confirm defines an optional confirmation dialog that appears before the action is executed.

=head1 VERSION

version 1.114

=head2 dismissText

dismissText defines the label for the cancel button in the dialog.
When not specified, defaults to "Cancel". This button cancels the action.

=head2 okText

okText defines the label for the confirmation button in the dialog.
When not specified, defaults to "Okay". This button proceeds with the action.

=head2 text

text defines the main message displayed in the confirmation dialog.
This should be a clear question or statement asking the user to confirm their action.

=head2 title

title defines the title text displayed at the top of the confirmation dialog.
When not specified, a default title will be used.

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
