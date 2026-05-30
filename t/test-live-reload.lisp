;;;; test-live-reload.lisp
;;;;
;;;; FiveAM unit-test suite for the live-reload server.
;;;;
;;;; Design notes
;;;; ------------
;;;; * Every test rebinds the relevant global special variables with LET so
;;;;   that the real, process-wide state (*live-reload-clients*, *files*,
;;;;   *file-adder-mailbox*) is never polluted.  This keeps the tests
;;;;   deterministic and order-independent.
;;;; * We never start the inotify watcher thread, the websocket server, or
;;;;   the clack/ningle web app, so no sockets / OS threads are created.
;;;; * package.lisp exports ADD, RUN-THREAD, STOP, *LIVE-RELOAD-CLIENTS* and
;;;;   SEND-UPDATE-URL.  Those are reached with single-colon `live-reload:'.
;;;;   The remaining internals worth unit-testing (ADD-FILE-TO-LISTENER, the
;;;;   *FILES* / *FILE-ADDER-MAILBOX* specials, and the MLCAR macro) are not
;;;;   exported and are reached with the double-colon `live-reload::' syntax.
;;;;
;;;; What is intentionally NOT tested
;;;; --------------------------------
;;;; * The websocket / ningle routes and the live-reload-ws start/stop entry
;;;;   points are integration concerns (they bind sockets); they are left to
;;;;   the manual E2E demo scripts in t/test*.ros.

(defpackage #:test-live-reload
  (:use #:cl #:fiveam)
  (:export #:test-live-reload         ; the suite
           #:run-live-reload-test))   ; convenience entry point

(in-package #:test-live-reload)

;;; ---------------------------------------------------------------------------
;;; Suite
;;; ---------------------------------------------------------------------------

(def-suite test-live-reload
  :description "Unit tests for the live-reload Common Lisp server.")

(in-suite test-live-reload)

(defun run-live-reload-test ()
  "Run the whole live-reload test suite, returning the FiveAM results."
  (run! 'test-live-reload))

;;; ---------------------------------------------------------------------------
;;; A fake websocket client + a WSD:SEND method that records what was sent.
;;;
;;; SEND-UPDATE-URL calls (wsd:send client <string>) for every key in
;;; *live-reload-clients*.  WSD:SEND is the real generic function from
;;; websocket-driver, so the cleanest interception is to specialise it on a
;;; fake client class of our own and capture the payload there.
;;; ---------------------------------------------------------------------------

(defclass fake-ws-client ()
  ((sent :initform '() :accessor fake-ws-client-sent
         :documentation "Messages sent to this client, newest first."))
  (:documentation "Stand-in for a websocket-driver client used by the tests."))

(defmethod websocket-driver:send ((client fake-ws-client) message &key &allow-other-keys)
  "Record MESSAGE instead of pushing it over a real socket."
  (push message (fake-ws-client-sent client))
  message)

(defun only-message (client)
  "Return the single message recorded for CLIENT, asserting there is exactly one."
  (let ((sent (fake-ws-client-sent client)))
    (is (= 1 (length sent))
        "expected exactly one message for the client, got ~d" (length sent))
    (first sent)))

;;; ---------------------------------------------------------------------------
;;; send-update-url : JSON payload format
;;; ---------------------------------------------------------------------------

(test send-update-url-json-format
  "A single client receives the exact LiveReload `reload' JSON payload."
  (let ((live-reload:*live-reload-clients* (make-hash-table :test 'eql))
        (client (make-instance 'fake-ws-client)))
    (setf (gethash client live-reload:*live-reload-clients*) t)
    (live-reload:send-update-url "/foo")
    (is (string= "{\"command\":\"reload\",\"path\":\"/foo\",\"liveCSS\":\"true\"}"
                 (only-message client)))))

(test send-update-url-uses-url-verbatim
  "The url is interpolated verbatim into the `path' field."
  (let ((live-reload:*live-reload-clients* (make-hash-table :test 'eql))
        (client (make-instance 'fake-ws-client)))
    (setf (gethash client live-reload:*live-reload-clients*) t)
    (live-reload:send-update-url "/assets/app.css")
    (is (string= "{\"command\":\"reload\",\"path\":\"/assets/app.css\",\"liveCSS\":\"true\"}"
                 (only-message client)))))

(test send-update-url-broadcasts-to-all-clients
  "Every connected client receives the same payload (broadcast)."
  (let* ((live-reload:*live-reload-clients* (make-hash-table :test 'eql))
         (c1 (make-instance 'fake-ws-client))
         (c2 (make-instance 'fake-ws-client))
         (c3 (make-instance 'fake-ws-client))
         (expected "{\"command\":\"reload\",\"path\":\"/x\",\"liveCSS\":\"true\"}"))
    (dolist (c (list c1 c2 c3))
      (setf (gethash c live-reload:*live-reload-clients*) t))
    (live-reload:send-update-url "/x")
    (is (string= expected (only-message c1)))
    (is (string= expected (only-message c2)))
    (is (string= expected (only-message c3)))))

(test send-update-url-no-clients-is-a-no-op
  "Broadcasting with zero connected clients must not signal an error."
  (let ((live-reload:*live-reload-clients* (make-hash-table :test 'eql)))
    (finishes (live-reload:send-update-url "/whatever"))))

;;; ---------------------------------------------------------------------------
;;; add : enqueues the right message on the mailbox
;;; ---------------------------------------------------------------------------

(test add-enqueues-path-url-and-mask
  "ADD posts (path url in-close-write) onto the file-adder mailbox."
  (let ((live-reload::*file-adder-mailbox*
          (sb-concurrency:make-mailbox :name "test-file-adder")))
    (live-reload:add #p"/tmp/x.html" "/x")
    (let ((msg (sb-concurrency:receive-message live-reload::*file-adder-mailbox*)))
      (is (equal #p"/tmp/x.html" (first msg)))
      (is (string= "/x" (second msg)))
      (is (eql inotify:in-close-write (third msg)))
      (is (= 3 (length msg))))))

(test stop-enqueues-stop-token
  "STOP posts the \"stop\" sentinel onto the mailbox (loop-termination signal)."
  (let ((live-reload::*file-adder-mailbox*
          (sb-concurrency:make-mailbox :name "test-file-adder-stop")))
    (live-reload:stop)
    (is (equal "stop"
               (sb-concurrency:receive-message live-reload::*file-adder-mailbox*)))))

;;; ---------------------------------------------------------------------------
;;; add-file-to-listener : updates *files* and registers an inotify watch
;;;
;;; ADD-FILE-TO-LISTENER both mutates *files* and calls INOTIFY:ADD-WATCH on a
;;; real inotify handle.  We open a genuine inotify instance against a real
;;; temp file so the foreign ADD-WATCH call succeeds, then assert the *files*
;;; mutation.  If the platform cannot provide inotify (e.g. libfixposix is
;;; missing) the whole system would have failed to load long before this test
;;; runs, so guarding here would be redundant.
;;; ---------------------------------------------------------------------------

(defun call-with-temp-file (fn)
  "Create a temp file, call FN with its truename pathname, then delete it."
  (let ((path (uiop:with-temporary-file (:pathname p :keep t)
                p)))
    (unwind-protect (funcall fn path)
      (ignore-errors (delete-file path)))))

(test add-file-to-listener-records-url-in-files
  "ADD-FILE-TO-LISTENER pushes the url under the file key in *files*."
  (let ((live-reload::*files* (make-hash-table :test 'equal)))
    (call-with-temp-file
     (lambda (path)
       (let ((inot (inotify:make-inotify)))
         (unwind-protect
              (progn
                (live-reload::add-file-to-listener
                 inot (list path "/url-a" inotify:in-close-write))
                (is (member "/url-a" (gethash path live-reload::*files*)
                            :test 'equal)))
           (inotify:close-inotify inot)))))))

(test add-file-to-listener-pushnew-no-duplicates
  "Adding the same url twice does not create a duplicate (pushnew semantics)."
  (let ((live-reload::*files* (make-hash-table :test 'equal)))
    (call-with-temp-file
     (lambda (path)
       (let ((inot (inotify:make-inotify)))
         (unwind-protect
              (progn
                (live-reload::add-file-to-listener
                 inot (list path "/dup" inotify:in-close-write))
                (live-reload::add-file-to-listener
                 inot (list path "/dup" inotify:in-close-write))
                (is (= 1 (count "/dup" (gethash path live-reload::*files*)
                                :test 'string=))))
           (inotify:close-inotify inot)))))))

(test add-file-to-listener-multiple-urls-for-one-file
  "Different urls for the same file accumulate in the *files* entry."
  (let ((live-reload::*files* (make-hash-table :test 'equal)))
    (call-with-temp-file
     (lambda (path)
       (let ((inot (inotify:make-inotify)))
         (unwind-protect
              (progn
                (live-reload::add-file-to-listener
                 inot (list path "/one" inotify:in-close-write))
                (live-reload::add-file-to-listener
                 inot (list path "/two" inotify:in-close-write))
                (let ((urls (gethash path live-reload::*files*)))
                  (is (member "/one" urls :test 'equal))
                  (is (member "/two" urls :test 'equal))
                  (is (= 2 (length urls)))))
           (inotify:close-inotify inot)))))))

;;; ---------------------------------------------------------------------------
;;; mlcar : map-lambda-car syntactic sugar over mapcar
;;; ---------------------------------------------------------------------------

(test mlcar-maps-body-over-list
  "(mlcar (x list) body) expands to (mapcar (lambda (x) body) list)."
  (is (equal '(1 4 9)
             (live-reload::mlcar (x '(1 2 3)) (* x x)))))

(test mlcar-empty-list
  "mlcar over the empty list yields the empty list."
  (is (equal '() (live-reload::mlcar (x '()) (* x x)))))

;;; ---------------------------------------------------------------------------
;;; live-reload-ws::*live-reload-hello-string* : valid LiveReload handshake
;;; ---------------------------------------------------------------------------

(defun contains-p (needle haystack)
  "True when string NEEDLE occurs as a substring of HAYSTACK."
  (and (search needle haystack) t))

(test hello-string-is-a-nonempty-string
  (is (stringp live-reload-ws::*live-reload-hello-string*))
  (is (plusp (length live-reload-ws::*live-reload-hello-string*))))

(test hello-string-announces-hello-command
  "The handshake must carry the \"hello\" command."
  (is (contains-p "\"command\":\"hello\""
                  live-reload-ws::*live-reload-hello-string*)))

(test hello-string-declares-official-protocol
  "The handshake must advertise the official LiveReload v7 protocol url."
  (is (contains-p "http://livereload.com/protocols/official-7"
                  live-reload-ws::*live-reload-hello-string*)))

(test hello-string-looks-like-json-object
  "Sanity check that the handshake is a JSON object literal."
  (let ((s live-reload-ws::*live-reload-hello-string*))
    (is (char= #\{ (char s 0)))
    (is (char= #\} (char s (1- (length s)))))
    (is (contains-p "\"protocols\":[" s))))

;;; ---------------------------------------------------------------------------
;;; lack.middleware.live.reload:*lack-middleware-live-reload*
;;;
;;; The middleware is an app->app wrapper.  Building the wrapper (funcalling it
;;; with an inner app) calls LIVE-RELOAD-WS:ENSURE-RUNNING, which would boot
;;; Hunchentoot and bind a socket on 35729 -- leaking a listening server after
;;; the suite finishes.  The tests below stub ENSURE-RUNNING to a no-op (and
;;; rebind *FILE-ADDER-MAILBOX*) so the suite stays hermetic: no server, no
;;; socket, no global state touched.  Server startup itself is covered by the
;;; E2E layer.
;;; ---------------------------------------------------------------------------

(defmacro with-stubbed-ensure-running (&body body)
  "Run BODY with LIVE-RELOAD-WS:ENSURE-RUNNING temporarily replaced by a no-op,
restoring the original definition afterwards."
  (let ((saved (gensym "SAVED")))
    `(let ((,saved (fdefinition 'live-reload-ws::ensure-running)))
       (unwind-protect
            (progn
              (setf (fdefinition 'live-reload-ws::ensure-running)
                    (lambda (&rest args) (declare (ignore args)) nil))
              ,@body)
         (setf (fdefinition 'live-reload-ws::ensure-running) ,saved)))))

(test middleware-is-a-function
  "The middleware value is an app->app wrapper that yields a callable app."
  (with-stubbed-ensure-running
    (is (functionp lack.middleware.live.reload:*lack-middleware-live-reload*))
    (is (functionp
         (funcall lack.middleware.live.reload:*lack-middleware-live-reload*
                  (lambda (env) (declare (ignore env)) '(200 () ("ok"))))))))

(test middleware-registers-pathname-results-for-watching
  "When the inner app returns a pathname body, the wrapped app registers that
file for watching via LIVE-RELOAD:ADD with the request's :path-info url."
  (with-stubbed-ensure-running
    (let ((live-reload::*file-adder-mailbox*
            (sb-concurrency:make-mailbox :name "test-mw")))
      (let* ((page #p"/tmp/mw-page.html")
             (inner (lambda (env)
                      (declare (ignore env))
                      (list 200 '(:content-type "text/html") page)))
             (wrapped (funcall
                       lack.middleware.live.reload:*lack-middleware-live-reload*
                       inner)))
        (is (functionp wrapped))
        (funcall wrapped (list :path-info "/page"))
        (is (equal (list page "/page" inotify:in-close-write)
                   (sb-concurrency:receive-message-no-hang
                    live-reload::*file-adder-mailbox*)))))))

(test middleware-passes-through-non-pathname-results
  "A non-pathname body is returned unchanged and registers nothing."
  (with-stubbed-ensure-running
    (let ((live-reload::*file-adder-mailbox*
            (sb-concurrency:make-mailbox :name "test-mw-passthrough")))
      (let* ((response (list 200 '(:content-type "text/plain") (list "hello")))
             (wrapped (funcall
                       lack.middleware.live.reload:*lack-middleware-live-reload*
                       (lambda (env) (declare (ignore env)) response))))
        (is (equal response (funcall wrapped (list :path-info "/x"))))
        (is (null (sb-concurrency:receive-message-no-hang
                   live-reload::*file-adder-mailbox*)))))))
