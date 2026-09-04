unit LetsAssistVersion;

{$mode objfpc}{$H+}

interface

{ One place for the build number. It was written out by hand in the window
  title, the protocol version, the ALPN and the startup log line, and they had
  already drifted: 0.3.111 announced itself on the wire as 0.3.109. Worse, the
  title bar carried no version at all, so a peer could not be identified from
  a screenshot or by the person running it.

  One place, and still two forms of the same number: the compiler cannot make
  the text out of the three constants, nor the constants out of the text. So
  they are written twice and checked against each other in ProtocolTests -
  which is what caught 0.3.144 announcing itself on the wire as 0.3.143. }
const
  LETSASSIST_VERSION_MAJOR = 0;
  LETSASSIST_VERSION_MINOR = 3;
  LETSASSIST_VERSION_PATCH = 181;
  LETSASSIST_VERSION = '0.3.181';

implementation

end.
