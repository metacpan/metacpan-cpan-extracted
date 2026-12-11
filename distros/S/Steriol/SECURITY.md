# Security policy

Steriol decodes untrusted input, so a crash, a hang, unbounded memory use
or a wrong result on crafted bytes is a security problem.

Report a vulnerability privately by email to druud@cpan.org, not in a
public issue. Include the Steriol version, the backend
(`Steriol::Decoder->backend`), your perl (`perl -V`) and, if you can, the
smallest document that shows it (as hex).

You get an answer within a week. A fix comes in a new release; its
Changes entry names the problem once the release is out.

Other bugs go to the issue tracker:
https://github.com/isolution-nl/Steriol/issues (source:
https://github.com/isolution-nl/Steriol).
