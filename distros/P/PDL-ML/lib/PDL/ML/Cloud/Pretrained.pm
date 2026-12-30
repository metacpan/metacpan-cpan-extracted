package PDL::ML::Cloud::Pretrained;

use 5.016;
use strict;
use warnings;
use parent qw(PDL::ML::Cloud::GCP);
use Carp qw(croak);
use MIME::Base64 ();

our $VERSION = '0.007';

my $BCP47_RE = qr/\A[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*\z/;

sub CLONE_SKIP { 1 }

sub _default_location { return 'global'; }

sub _service_label { return 'Pretrained'; }

sub _user_project_headers {
    my ($self) = @_;
    return { 'X-Goog-User-Project' => $self->{project} };
}

sub annotate_image {
    my ($self, $image, $features, %opts) = @_;
    croak 'image must be a hashref' unless ref($image) eq 'HASH';
    my @keys = keys %$image;
    croak 'image must specify exactly one of gcs_uri, base64, or bytes'
        unless @keys == 1;

    my $img_obj;
    if (exists $image->{gcs_uri}) {
        my $uri = $image->{gcs_uri};
        croak 'gcs_uri must match gs://...'
            unless defined $uri && !ref($uri) && $uri =~ m{\Ags://.+};
        $img_obj = { source => { gcsImageUri => $uri } };
    }
    elsif (exists $image->{base64}) {
        my $b64 = $image->{base64};
        croak 'base64 must be a non-empty string'
            unless defined $b64 && !ref($b64) && length $b64;
        $img_obj = { content => $b64 };
    }
    elsif (exists $image->{bytes}) {
        my $bytes = $image->{bytes};
        croak 'bytes must be a non-empty string'
            unless defined $bytes && !ref($bytes) && length $bytes;
        $img_obj = { content => MIME::Base64::encode_base64($bytes, '') };
    }
    else {
        croak 'image must specify exactly one of gcs_uri, base64, or bytes';
    }

    croak 'features must be a non-empty arrayref'
        unless ref($features) eq 'ARRAY' && @$features;
    my @feat_list;
    for my $f (@$features) {
        if (defined $f && !ref($f) && length $f) {
            push @feat_list, { type => $f };
        }
        elsif (ref($f) eq 'HASH' && defined $f->{type} && !ref($f->{type}) && length $f->{type}) {
            push @feat_list, $f;
        }
        else {
            croak 'Each feature must be a non-empty string or hashref with type';
        }
    }

    my $url = 'https://vision.googleapis.com/v1/images:annotate';
    return $self->_request(
        'POST',
        $url,
        { requests => [ { image => $img_obj, features => \@feat_list, %opts } ] },
        $self->_user_project_headers,
    );
}

sub _analyze_document {
    my ($self, $endpoint, $text, %opts) = @_;
    croak 'text must be a defined scalar string'
        unless defined $text && !ref($text);
    my $type = exists $opts{type} ? delete $opts{type} : 'PLAIN_TEXT';
    my $enc  = exists $opts{encoding_type} ? delete $opts{encoding_type} : 'UTF8';
    my $lang = delete $opts{language};
    if (%opts) {
        my $bad = join(', ', sort keys %opts);
        croak "Unknown options: $bad";
    }
    my %doc = (
        type    => $type,
        content => $text,
    );
    $doc{language} = $lang if defined $lang;
    my $url = "https://language.googleapis.com/v1/documents:$endpoint";
    return $self->_request(
        'POST',
        $url,
        { document => \%doc, encodingType => $enc },
        $self->_user_project_headers,
    );
}

sub analyze_sentiment {
    my ($self, $text, %opts) = @_;
    return $self->_analyze_document('analyzeSentiment', $text, %opts);
}

sub analyze_entities {
    my ($self, $text, %opts) = @_;
    return $self->_analyze_document('analyzeEntities', $text, %opts);
}

sub translate_text {
    my ($self, $texts, $target_lang, %opts) = @_;
    my $contents;
    if (defined $texts && !ref($texts)) {
        $contents = [$texts];
    }
    elsif (ref($texts) eq 'ARRAY' && @$texts) {
        for my $t (@$texts) {
            croak 'All elements of texts must be defined scalar strings'
                unless defined $t && !ref($t);
        }
        $contents = $texts;
    }
    else {
        croak 'texts must be a string or non-empty arrayref of strings';
    }

    croak 'target_lang is required' unless defined $target_lang && !ref($target_lang);
    croak "Invalid target_lang '$target_lang'" unless $target_lang =~ $BCP47_RE;

    my $src  = delete $opts{source_language};
    my $mime = exists $opts{mime_type} ? delete $opts{mime_type} : 'text/plain';
    if (defined $src) {
        croak "Invalid source_language '$src'"
            if ref($src) || $src !~ $BCP47_RE;
    }

    my ($proj, $loc) = ($self->{project}, $self->{location});
    my $url = "https://translation.googleapis.com/v3/projects/$proj/locations/$loc:translateText";
    my %payload = (
        contents           => $contents,
        targetLanguageCode => $target_lang,
        mimeType           => $mime,
        %opts,
    );
    $payload{sourceLanguageCode} = $src if defined $src;
    return $self->_request('POST', $url, \%payload);
}

1;
__END__

=head1 NAME

PDL::ML::Cloud::Pretrained - Optional Google Cloud Vision, Natural Language, and Translation v3 REST client

=head1 SYNOPSIS

    use PDL::ML::Cloud::Pretrained;

    my $pre = PDL::ML::Cloud::Pretrained->new(
        project      => 'my-gcp-project',
        access_token => $token,
    );
    my $tr = $pre->translate_text('Hello world', 'es');

=head1 DESCRIPTION

C<PDL::ML::Cloud::Pretrained> is an optional, zero-hard-dependency REST client
for Google Cloud Vision (C<images:annotate>), Cloud Natural Language
(C<analyzeSentiment>, C<analyzeEntities>), and Cloud Translation v3
(C<translateText>).

Inherits authentication, HTTPS transport, and token redaction from
L<PDL::ML::Cloud::GCP>. Sends C<X-Goog-User-Project> on Vision and Natural
Language requests so Application Default Credentials succeed.

=head1 METHODS

=head2 new

=for ref

Create a pre-trained GCP ML API client for a project and location (default C<'global'>).

=for usage

    my $pre = PDL::ML::Cloud::Pretrained->new(
        project => $proj, location => 'global', access_token => $tok);

=head2 annotate_image

=for ref

Annotate an image using Google Cloud Vision C<images:annotate>.

=for usage

    my $res = $pre->annotate_image(
        { gcs_uri => 'gs://bucket/img.jpg' }, ['LABEL_DETECTION']);

=head2 analyze_sentiment

=for ref

Analyze sentiment of text using Google Cloud Natural Language.

=for usage

    my $res = $pre->analyze_sentiment('PDL is fast and fun.');

=head2 analyze_entities

=for ref

Extract named entities from text using Google Cloud Natural Language.

=for usage

    my $res = $pre->analyze_entities('Google Cloud Vertex AI runs in us-central1.');

=head2 translate_text

=for ref

Translate text using Google Cloud Translation v3.

=for usage

    my $res = $pre->translate_text('Hello', 'es', source_language => 'en');

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
