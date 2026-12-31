package App::ACM;

use strict;
use warnings;

use Amazon::API::ACM;
use Carp;

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent 'App::Command';

__PACKAGE__->follow_best_practice();
__PACKAGE__->mk_accessors(qw(domain validation_method));

########################################################################
sub _api_class { return 'Amazon::API::ACM'; }
########################################################################

########################################################################
sub delete_certificate {
########################################################################
  my ( $self, $cert_arn ) = @_;

  croak "usage: delete_certificate(certificate-arn)\n"
    if !$cert_arn;

  return $self->_request( 'DeleteCertificate', { CertificateArn => $cert_arn } );
}

########################################################################
sub list_certificates {
########################################################################
  my ($self) = @_;

  return $self->_request( 'ListCertificates', {}, 'CertificateSummaryList' );
}

########################################################################
sub describe_certificate {
########################################################################
  my ( $self, $cert_arn, $query ) = @_;

  croak "usage: descrirbe_certificate(certificate-arn, [query])\n"
    if !$cert_arn;

  return $self->_request( 'DescribeCertificate', { CertificateArn => $cert_arn }, $query );
}

########################################################################
sub list_tags_for_certificate {
########################################################################
  my ( $self, $arn ) = @_;

  croak 'usage: list_tags_for_certificate(certificate-arn)'
    if !$arn;

  return $self->_request( 'ListTagsForCertificate', { CertificateArn => $arn }, 'Tags' );
}

########################################################################
# returns the certificate arn
########################################################################
sub request_certificate {
########################################################################
  my ( $self, $domain, $validation_method, $tags ) = @_;

  $domain //= $self->get_domain;

  croak "usage: request_certificate(domain, [validation-method])\n"
    if !$domain;

  my $method = $validation_method // $self->get_validation_method // 'DNS';

  return $self->_request( 'RequestCertificate',
    { DomainName => $domain, ValidationMethod => $method, $tags ? ( Tags => $tags ) : () },
    'CertificateArn', );
}

1;
