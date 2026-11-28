# Native LX direct URL integration (staging)

Upstream: Any Listen LX API Source Loader 0.1.7, Apache-2.0,
commit 1d88ccad40e823e52e9255953a87939b9e0d4af3.

The native extension provides the persistent isolates, request API, metadata
conversion, source selection and dynamic enable/disable management. Studio's
only intentional changes to that extension are:

* Use a distinct extension identity and local signing key.
* Remove the configuration UI's three-source cap.
* Return the source URL and actual selected quality directly, without Range
  verification or an Any Listen media proxy. Avoid logging full signed URLs.

No private source scripts, keys or audio files are included. The build script
fetches the exact upstream commit, preserves its LICENSE, and fails if the
expected source differs. CI uses a disposable test key; it is not a production
update identity.

The reference fixture checks two consecutive resolutions on one initialized
script, native metadata requests, no media requests, and source enable/disable.
It installs only a synthetic source in the independent reference instance,
then removes the test extension. The thin Studio transport now forwards the existing Any Listen metadata
structure to the persistent official host. The fixture tests that transport
as well as native quality selection. Production cutover is not performed by
these files; native source preference migration and live host
isolation/compatibility still require validation before cutover.
