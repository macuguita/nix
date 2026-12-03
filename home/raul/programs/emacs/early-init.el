;;; -*- lexical-binding: t; -*-

;; Packages come from Nix. Keep the user package directory apart from the old
;; `elpa/' one, whose downloaded copies would otherwise shadow them.
(setq package-user-dir (locate-user-emacs-file "elpa-user"))

;; typst-ts-mode's autoloads call `define-compilation-mode', which is not
;; loaded yet when packages are activated.
(require 'compile)
