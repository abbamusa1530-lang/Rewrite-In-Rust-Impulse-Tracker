;; title: borrow-checker-rage-quit-predictor
;; version: 1.0.0
;; summary: Predicts Rust rewrite abandonment based on developer frustration patterns
;; description: Analyzes borrow checker struggles and estimates days until developers return to garbage collection

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-invalid-input (err u202))
(define-constant err-already-exists (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-status (err u205))

;; Prediction thresholds and weights
(define-constant high-frustration-threshold u70)
(define-constant base-abandonment-days u90)
(define-constant frustration-weight u2)
(define-constant experience-weight u3)
(define-constant max-frustration-level u100)
(define-constant max-prediction-days u365)

;; Status codes
(define-constant status-active u1)
(define-constant status-struggling u2)
(define-constant status-abandoned u3)
(define-constant status-completed u4)
(define-constant status-returned-to-gc u5)

;; Data Variables
(define-data-var total-projects-tracked uint u0)
(define-data-var total-abandonments uint u0)
(define-data-var total-completions uint u0)
(define-data-var average-abandonment-time uint u0)
(define-data-var system-active bool true)

;; Data Maps

;; Track individual rewrite projects
(define-map rewrite-projects
  { project-id: uint }
  {
    developer: principal,
    project-name: (string-ascii 128),
    original-language: (string-ascii 32),
    start-block: uint,
    status: uint,
    frustration-level: uint,
    borrow-checker-errors: uint,
    lifetime-issues: uint,
    predicted-abandonment-days: uint
  }
)

;; Track frustration events and incidents
(define-map frustration-events
  { project-id: uint, event-id: uint }
  {
    event-type: (string-ascii 64),
    severity: uint,
    timestamp: uint,
    description: (string-ascii 256),
    resolved: bool
  }
)

;; Developer experience and patterns
(define-map developer-profiles
  { developer: principal }
  {
    total-projects: uint,
    abandoned-projects: uint,
    completed-projects: uint,
    average-frustration: uint,
    rust-experience-level: uint,
    abandonment-rate: uint
  }
)

;; Project outcome predictions
(define-map predictions
  { project-id: uint }
  {
    initial-prediction: uint,
    current-prediction: uint,
    confidence-score: uint,
    last-updated: uint,
    prediction-factors: (string-ascii 256)
  }
)

;; Counters for generating IDs
(define-map project-counter
  { developer: principal }
  { count: uint }
)

(define-map event-counter
  { project-id: uint }
  { count: uint }
)

;; Historical data for pattern analysis
(define-map historical-outcomes
  { outcome-id: uint }
  {
    project-id: uint,
    actual-days-to-outcome: uint,
    predicted-days: uint,
    final-status: uint,
    frustration-at-end: uint
  }
)

(define-data-var outcome-counter uint u0)

;; Public Functions

;; Register a new rewrite project for tracking
(define-public (register-project 
    (project-name (string-ascii 128))
    (original-language (string-ascii 32))
    (rust-experience uint)
  )
  (let
    (
      (developer tx-sender)
      (counter (default-to { count: u0 } (map-get? project-counter { developer: developer })))
      (project-id (+ (get count counter) u1))
      (initial-prediction (calculate-initial-prediction rust-experience))
    )
    (asserts! (var-get system-active) err-unauthorized)
    (asserts! (> (len project-name) u0) err-invalid-input)
    (asserts! (<= rust-experience u10) err-invalid-input)
    
    ;; Create project record
    (map-set rewrite-projects
      { project-id: project-id }
      {
        developer: developer,
        project-name: project-name,
        original-language: original-language,
        start-block: stacks-block-height,
        status: status-active,
        frustration-level: u0,
        borrow-checker-errors: u0,
        lifetime-issues: u0,
        predicted-abandonment-days: initial-prediction
      }
    )
    
    ;; Initialize prediction
    (map-set predictions
      { project-id: project-id }
      {
        initial-prediction: initial-prediction,
        current-prediction: initial-prediction,
        confidence-score: u50,
        last-updated: stacks-block-height,
        prediction-factors: "Initial assessment based on experience level"
      }
    )
    
    ;; Update counters
    (map-set project-counter
      { developer: developer }
      { count: project-id }
    )
    
    (var-set total-projects-tracked (+ (var-get total-projects-tracked) u1))
    
    ;; Initialize or update developer profile
    (update-developer-profile developer rust-experience)
    
    (ok project-id)
  )
)

;; Report a frustration event
(define-public (report-frustration-event
    (project-id uint)
    (event-type (string-ascii 64))
    (severity uint)
    (description (string-ascii 256))
  )
  (let
    (
      (project (map-get? rewrite-projects { project-id: project-id }))
      (event-count (default-to { count: u0 } (map-get? event-counter { project-id: project-id })))
      (event-id (+ (get count event-count) u1))
    )
    (asserts! (is-some project) err-not-found)
    (asserts! (is-eq (get developer (unwrap-panic project)) tx-sender) err-unauthorized)
    (asserts! (<= severity u10) err-invalid-input)
    (asserts! (> (len event-type) u0) err-invalid-input)
    
    ;; Record event
    (map-set frustration-events
      { project-id: project-id, event-id: event-id }
      {
        event-type: event-type,
        severity: severity,
        timestamp: stacks-block-height,
        description: description,
        resolved: false
      }
    )
    
    ;; Update event counter
    (map-set event-counter
      { project-id: project-id }
      { count: event-id }
    )
    
    ;; Update project frustration and specific error counts
    (update-project-frustration project-id event-type severity)
    
    ;; Recalculate prediction
    (recalculate-prediction project-id)
    
    (ok event-id)
  )
)

;; Mark frustration event as resolved
(define-public (resolve-frustration-event (project-id uint) (event-id uint))
  (let
    (
      (project (map-get? rewrite-projects { project-id: project-id }))
      (event (map-get? frustration-events { project-id: project-id, event-id: event-id }))
    )
    (asserts! (is-some project) err-not-found)
    (asserts! (is-some event) err-not-found)
    (asserts! (is-eq (get developer (unwrap-panic project)) tx-sender) err-unauthorized)
    
    (map-set frustration-events
      { project-id: project-id, event-id: event-id }
      (merge (unwrap-panic event) { resolved: true })
    )
    
    ;; Slightly reduce frustration when issues are resolved
    (reduce-project-frustration project-id (get severity (unwrap-panic event)))
    
    (ok true)
  )
)

;; Update project status
(define-public (update-project-status (project-id uint) (new-status uint))
  (let
    (
      (project (map-get? rewrite-projects { project-id: project-id }))
      (start-time (get start-block (unwrap-panic project)))
      (elapsed-days (/ (- stacks-block-height start-time) u144))  ;; Approximate blocks per day
    )
    (asserts! (is-some project) err-not-found)
    (asserts! (is-eq (get developer (unwrap-panic project)) tx-sender) err-unauthorized)
    (asserts! (or (is-eq new-status status-abandoned) 
                  (or (is-eq new-status status-completed)
                      (or (is-eq new-status status-struggling)
                          (is-eq new-status status-returned-to-gc))))
              err-invalid-status)
    
    ;; Update project status
    (map-set rewrite-projects
      { project-id: project-id }
      (merge (unwrap-panic project) { status: new-status })
    )
    
    ;; Record outcome if final status
    (if (or (is-eq new-status status-abandoned) 
            (or (is-eq new-status status-completed)
                (is-eq new-status status-returned-to-gc)))
      (record-outcome project-id new-status elapsed-days)
      true
    )
    
    ;; Update global stats
    (if (is-eq new-status status-abandoned)
      (var-set total-abandonments (+ (var-get total-abandonments) u1))
      (if (is-eq new-status status-completed)
        (var-set total-completions (+ (var-get total-completions) u1))
        true
      )
    )
    
    ;; Update developer profile
    (update-developer-outcome (get developer (unwrap-panic project)) new-status)
    
    (ok true)
  )
)

;; Admin toggle system
(define-public (toggle-system (active bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-active active)
    (ok active)
  )
)

;; Read-Only Functions

;; Get project details
(define-read-only (get-project (project-id uint))
  (map-get? rewrite-projects { project-id: project-id })
)

;; Get prediction for project
(define-read-only (get-prediction (project-id uint))
  (map-get? predictions { project-id: project-id })
)

;; Get frustration event
(define-read-only (get-frustration-event (project-id uint) (event-id uint))
  (map-get? frustration-events { project-id: project-id, event-id: event-id })
)

;; Get developer profile
(define-read-only (get-developer-profile (developer principal))
  (map-get? developer-profiles { developer: developer })
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-projects: (var-get total-projects-tracked),
    total-abandonments: (var-get total-abandonments),
    total-completions: (var-get total-completions),
    abandonment-rate: (calculate-abandonment-rate),
    average-abandonment-time: (var-get average-abandonment-time)
  })
)

;; Get historical outcome
(define-read-only (get-historical-outcome (outcome-id uint))
  (map-get? historical-outcomes { outcome-id: outcome-id })
)

;; Calculate risk score for a project
(define-read-only (calculate-risk-score (project-id uint))
  (let
    (
      (project (map-get? rewrite-projects { project-id: project-id }))
    )
    (match project
      project-data
        (let
          (
            (frustration (get frustration-level project-data))
            (borrow-errors (get borrow-checker-errors project-data))
            (lifetime-errors (get lifetime-issues project-data))
            (risk-score (+ frustration (+ (* borrow-errors u3) (* lifetime-errors u2))))
          )
          (ok (if (> risk-score u100) u100 risk-score))
        )
      (err err-not-found)
    )
  )
)

;; Get project event count
(define-read-only (get-event-count (project-id uint))
  (default-to { count: u0 } (map-get? event-counter { project-id: project-id }))
)

;; Check system status
(define-read-only (is-system-active)
  (ok (var-get system-active))
)

;; Private Functions

;; Calculate initial prediction based on experience
(define-private (calculate-initial-prediction (experience uint))
  (if (<= experience u2)
    u60   ;; Low experience: 60 days predicted
    (if (<= experience u5)
      u90   ;; Medium experience: 90 days
      u180  ;; High experience: 180 days
    )
  )
)

;; Update project frustration level
(define-private (update-project-frustration (project-id uint) (event-type (string-ascii 64)) (severity uint))
  (let
    (
      (project (unwrap-panic (map-get? rewrite-projects { project-id: project-id })))
      (current-frustration (get frustration-level project))
      (new-frustration (if (> (+ current-frustration (* severity u5)) max-frustration-level)
                         max-frustration-level
                         (+ current-frustration (* severity u5))))
      (is-borrow-error (is-eq event-type "borrow-checker"))
      (is-lifetime-error (is-eq event-type "lifetime-error"))
    )
    (map-set rewrite-projects
      { project-id: project-id }
      (merge project 
        {
          frustration-level: new-frustration,
          borrow-checker-errors: (if is-borrow-error 
                                   (+ (get borrow-checker-errors project) u1)
                                   (get borrow-checker-errors project)),
          lifetime-issues: (if is-lifetime-error
                             (+ (get lifetime-issues project) u1)
                             (get lifetime-issues project)),
          status: (if (>= new-frustration high-frustration-threshold)
                    status-struggling
                    (get status project))
        }
      )
    )
  )
)

;; Reduce frustration when issues resolved
(define-private (reduce-project-frustration (project-id uint) (severity uint))
  (let
    (
      (project (unwrap-panic (map-get? rewrite-projects { project-id: project-id })))
      (current-frustration (get frustration-level project))
      (reduction (* severity u3))
      (new-frustration (if (> current-frustration reduction)
                         (- current-frustration reduction)
                         u0))
    )
    (map-set rewrite-projects
      { project-id: project-id }
      (merge project { frustration-level: new-frustration })
    )
  )
)

;; Recalculate abandonment prediction
(define-private (recalculate-prediction (project-id uint))
  (let
    (
      (project (unwrap-panic (map-get? rewrite-projects { project-id: project-id })))
      (current-pred (unwrap-panic (map-get? predictions { project-id: project-id })))
      (frustration (get frustration-level project))
      (borrow-errors (get borrow-checker-errors project))
      (base-days (get initial-prediction current-pred))
      (frustration-factor (/ (* frustration frustration-weight) u10))
      (error-factor (/ (* borrow-errors u5) u10))
      (new-prediction (if (> base-days (+ frustration-factor error-factor))
                        (- base-days (+ frustration-factor error-factor))
                        u10))  ;; Minimum 10 days
      (confidence (if (>= frustration high-frustration-threshold) u80 u50))
    )
    (map-set predictions
      { project-id: project-id }
      (merge current-pred
        {
          current-prediction: new-prediction,
          confidence-score: confidence,
          last-updated: stacks-block-height,
          prediction-factors: "Updated based on frustration events"
        }
      )
    )
  )
)

;; Update developer profile
(define-private (update-developer-profile (developer principal) (experience uint))
  (let
    (
      (profile (default-to
        { total-projects: u0, abandoned-projects: u0, completed-projects: u0, 
          average-frustration: u0, rust-experience-level: experience, abandonment-rate: u0 }
        (map-get? developer-profiles { developer: developer })
      ))
    )
    (map-set developer-profiles
      { developer: developer }
      (merge profile { total-projects: (+ (get total-projects profile) u1) })
    )
  )
)

;; Update developer outcome stats
(define-private (update-developer-outcome (developer principal) (outcome-status uint))
  (let
    (
      (profile (unwrap-panic (map-get? developer-profiles { developer: developer })))
    )
    (if (is-eq outcome-status status-abandoned)
      (map-set developer-profiles
        { developer: developer }
        (merge profile 
          { 
            abandoned-projects: (+ (get abandoned-projects profile) u1),
            abandonment-rate: (calculate-developer-abandonment-rate 
                               (+ (get abandoned-projects profile) u1)
                               (get total-projects profile))
          }
        )
      )
      (if (is-eq outcome-status status-completed)
        (map-set developer-profiles
          { developer: developer }
          (merge profile { completed-projects: (+ (get completed-projects profile) u1) })
        )
        true
      )
    )
  )
)

;; Record final outcome
(define-private (record-outcome (project-id uint) (final-status uint) (actual-days uint))
  (let
    (
      (project (unwrap-panic (map-get? rewrite-projects { project-id: project-id })))
      (prediction (unwrap-panic (map-get? predictions { project-id: project-id })))
      (outcome-id (+ (var-get outcome-counter) u1))
    )
    (map-set historical-outcomes
      { outcome-id: outcome-id }
      {
        project-id: project-id,
        actual-days-to-outcome: actual-days,
        predicted-days: (get current-prediction prediction),
        final-status: final-status,
        frustration-at-end: (get frustration-level project)
      }
    )
    (var-set outcome-counter outcome-id)
    
    ;; Update average abandonment time if abandoned
    (if (is-eq final-status status-abandoned)
      (update-average-abandonment-time actual-days)
      true
    )
  )
)

;; Calculate global abandonment rate
(define-private (calculate-abandonment-rate)
  (let
    (
      (total (var-get total-projects-tracked))
      (abandoned (var-get total-abandonments))
    )
    (if (> total u0)
      (/ (* abandoned u100) total)
      u0
    )
  )
)

;; Calculate developer abandonment rate
(define-private (calculate-developer-abandonment-rate (abandoned uint) (total uint))
  (if (> total u0)
    (/ (* abandoned u100) total)
    u0
  )
)

;; Update average abandonment time
(define-private (update-average-abandonment-time (new-days uint))
  (let
    (
      (total-abandoned (var-get total-abandonments))
      (current-avg (var-get average-abandonment-time))
      (new-avg (if (> total-abandoned u0)
                 (/ (+ (* current-avg total-abandoned) new-days) (+ total-abandoned u1))
                 new-days))
    )
    (var-set average-abandonment-time new-avg)
  )
)

