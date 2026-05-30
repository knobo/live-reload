;;;; live-reload-test.asd
;;;;
;;;; Test system for live-reload.  Run with:
;;;;
;;;;     (asdf:test-system :live-reload-test)
;;;;
;;;; which loads the suite and signals an error if any FiveAM check fails, so
;;;; CI can rely on a non-zero exit / condition on failure.

(asdf:defsystem #:live-reload-test
  :description "FiveAM unit tests for the live-reload server."
  :author "live-reload contributors"
  :license "Specify license here"
  :version "0.0.1"
  :depends-on (#:live-reload
               #:fiveam)
  :pathname "t"
  :serial t
  :components ((:file "test-live-reload"))
  :perform (asdf:test-op (op system)
                         (declare (ignore op system))
                         ;; RUN! returns the list of results; EXPLAIN! prints a
                         ;; report and returns T only when everything passed.
                         (let ((suite (uiop:find-symbol* '#:test-live-reload
                                                         '#:test-live-reload)))
                           (unless (uiop:symbol-call '#:fiveam '#:run!
                                                     suite)
                             (error "live-reload-test: some FiveAM tests failed.")))))
