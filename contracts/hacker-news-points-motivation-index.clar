;; title: hacker-news-points-motivation-index
;; version: 1.0.0
;; summary: Tracks correlation between rewrite decisions and Hacker News trends
;; description: Monitors and correlates developer rewrite impulses with viral HN posts about Rust rewrites

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-invalid-input (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-unauthorized (err u104))

;; Minimum threshold for considering a post as "viral"
(define-constant viral-threshold u100)
(define-constant max-motivation-score u1000)
(define-constant base-correlation-weight u50)

;; Data Variables
(define-data-var total-tracked-posts uint u0)
(define-data-var total-rewrite-impulses uint u0)
(define-data-var average-motivation-score uint u0)
(define-data-var system-enabled bool true)

;; Data Maps

;; Tracks individual HN posts and their metrics
(define-map hn-posts
  { post-id: uint }
  {
    title: (string-ascii 256),
    points: uint,
    timestamp: uint,
    is-viral: bool,
    rewrite-mentions: uint
  }
)

;; Tracks developer rewrite impulses
(define-map rewrite-impulses
  { developer: principal, impulse-id: uint }
  {
    project-name: (string-ascii 128),
    motivation-source: uint,  ;; References post-id
    motivation-score: uint,
    timestamp: uint,
    language-from: (string-ascii 32),
    initiated: bool
  }
)

;; Developer statistics
(define-map developer-stats
  { developer: principal }
  {
    total-impulses: uint,
    impulses-acted-on: uint,
    average-motivation: uint,
    last-impulse-time: uint
  }
)

;; Correlation tracking between posts and impulses
(define-map post-influence
  { post-id: uint }
  {
    influenced-impulses: uint,
    total-motivation-generated: uint,
    average-time-to-impulse: uint
  }
)

;; Developer impulse counter for generating unique IDs
(define-map developer-impulse-counter
  { developer: principal }
  { count: uint }
)

;; Public Functions

;; Register a new HN post for tracking
(define-public (register-hn-post (post-id uint) (title (string-ascii 256)) (points uint) (rewrite-mentions uint))
  (let
    (
      (is-viral (>= points viral-threshold))
      (current-time stacks-block-height)
    )
    (asserts! (var-get system-enabled) err-unauthorized)
    (asserts! (is-none (map-get? hn-posts { post-id: post-id })) err-already-exists)
    (asserts! (> (len title) u0) err-invalid-input)
    
    (map-set hn-posts
      { post-id: post-id }
      {
        title: title,
        points: points,
        timestamp: current-time,
        is-viral: is-viral,
        rewrite-mentions: rewrite-mentions
      }
    )
    
    (map-set post-influence
      { post-id: post-id }
      {
        influenced-impulses: u0,
        total-motivation-generated: u0,
        average-time-to-impulse: u0
      }
    )
    
    (var-set total-tracked-posts (+ (var-get total-tracked-posts) u1))
    (ok post-id)
  )
)

;; Record a rewrite impulse from a developer
(define-public (record-rewrite-impulse 
    (project-name (string-ascii 128)) 
    (motivation-source uint) 
    (motivation-score uint)
    (language-from (string-ascii 32))
  )
  (let
    (
      (developer tx-sender)
      (current-time stacks-block-height)
      (impulse-count (default-to { count: u0 } (map-get? developer-impulse-counter { developer: developer })))
      (new-impulse-id (+ (get count impulse-count) u1))
      (post-data (map-get? hn-posts { post-id: motivation-source }))
    )
    (asserts! (var-get system-enabled) err-unauthorized)
    (asserts! (> (len project-name) u0) err-invalid-input)
    (asserts! (<= motivation-score max-motivation-score) err-invalid-input)
    (asserts! (is-some post-data) err-not-found)
    
    ;; Record the impulse
    (map-set rewrite-impulses
      { developer: developer, impulse-id: new-impulse-id }
      {
        project-name: project-name,
        motivation-source: motivation-source,
        motivation-score: motivation-score,
        timestamp: current-time,
        language-from: language-from,
        initiated: false
      }
    )
    
    ;; Update developer counter
    (map-set developer-impulse-counter
      { developer: developer }
      { count: new-impulse-id }
    )
    
    ;; Update developer stats
    (update-developer-stats developer motivation-score current-time)
    
    ;; Update post influence
    (update-post-influence motivation-source motivation-score current-time post-data)
    
    ;; Update global stats
    (var-set total-rewrite-impulses (+ (var-get total-rewrite-impulses) u1))
    (update-average-motivation motivation-score)
    
    (ok new-impulse-id)
  )
)

;; Mark an impulse as acted upon (rewrite actually started)
(define-public (mark-impulse-initiated (impulse-id uint))
  (let
    (
      (developer tx-sender)
      (impulse (map-get? rewrite-impulses { developer: developer, impulse-id: impulse-id }))
    )
    (asserts! (is-some impulse) err-not-found)
    
    (map-set rewrite-impulses
      { developer: developer, impulse-id: impulse-id }
      (merge (unwrap-panic impulse) { initiated: true })
    )
    
    ;; Update developer stats
    (let
      (
        (stats (default-to 
          { total-impulses: u0, impulses-acted-on: u0, average-motivation: u0, last-impulse-time: u0 }
          (map-get? developer-stats { developer: developer })
        ))
      )
      (map-set developer-stats
        { developer: developer }
        (merge stats { impulses-acted-on: (+ (get impulses-acted-on stats) u1) })
      )
    )
    
    (ok true)
  )
)

;; Update post points (for tracking viral growth)
(define-public (update-post-points (post-id uint) (new-points uint))
  (let
    (
      (post (map-get? hn-posts { post-id: post-id }))
    )
    (asserts! (is-some post) err-not-found)
    (asserts! (var-get system-enabled) err-unauthorized)
    
    (map-set hn-posts
      { post-id: post-id }
      (merge (unwrap-panic post) 
        { 
          points: new-points,
          is-viral: (>= new-points viral-threshold)
        }
      )
    )
    
    (ok true)
  )
)

;; Admin function to toggle system
(define-public (toggle-system (enabled bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set system-enabled enabled)
    (ok enabled)
  )
)

;; Read-Only Functions

;; Get HN post details
(define-read-only (get-hn-post (post-id uint))
  (map-get? hn-posts { post-id: post-id })
)

;; Get rewrite impulse details
(define-read-only (get-rewrite-impulse (developer principal) (impulse-id uint))
  (map-get? rewrite-impulses { developer: developer, impulse-id: impulse-id })
)

;; Get developer statistics
(define-read-only (get-developer-stats (developer principal))
  (map-get? developer-stats { developer: developer })
)

;; Get post influence metrics
(define-read-only (get-post-influence (post-id uint))
  (map-get? post-influence { post-id: post-id })
)

;; Get global statistics
(define-read-only (get-global-stats)
  (ok {
    total-tracked-posts: (var-get total-tracked-posts),
    total-rewrite-impulses: (var-get total-rewrite-impulses),
    average-motivation-score: (var-get average-motivation-score),
    system-enabled: (var-get system-enabled)
  })
)

;; Calculate correlation score between post and impulses
(define-read-only (calculate-correlation-score (post-id uint))
  (let
    (
      (post (map-get? hn-posts { post-id: post-id }))
      (influence (map-get? post-influence { post-id: post-id }))
    )
    (match post
      post-data
        (match influence
          influence-data
            (ok (+ 
              (* (get points post-data) base-correlation-weight)
              (* (get influenced-impulses influence-data) u100)
            ))
          (ok u0)
        )
      (err err-not-found)
    )
  )
)

;; Get developer impulse count
(define-read-only (get-developer-impulse-count (developer principal))
  (default-to { count: u0 } (map-get? developer-impulse-counter { developer: developer }))
)

;; Check if system is enabled
(define-read-only (is-system-enabled)
  (ok (var-get system-enabled))
)

;; Private Functions

;; Update developer statistics
(define-private (update-developer-stats (developer principal) (motivation uint) (timestamp uint))
  (let
    (
      (current-stats (default-to 
        { total-impulses: u0, impulses-acted-on: u0, average-motivation: u0, last-impulse-time: u0 }
        (map-get? developer-stats { developer: developer })
      ))
      (new-total (+ (get total-impulses current-stats) u1))
      (new-avg (/ (+ (* (get average-motivation current-stats) (get total-impulses current-stats)) motivation) new-total))
    )
    (map-set developer-stats
      { developer: developer }
      {
        total-impulses: new-total,
        impulses-acted-on: (get impulses-acted-on current-stats),
        average-motivation: new-avg,
        last-impulse-time: timestamp
      }
    )
  )
)

;; Update post influence metrics
(define-private (update-post-influence (post-id uint) (motivation uint) (current-time uint) (post-data (optional { title: (string-ascii 256), points: uint, timestamp: uint, is-viral: bool, rewrite-mentions: uint })))
  (let
    (
      (current-influence (default-to
        { influenced-impulses: u0, total-motivation-generated: u0, average-time-to-impulse: u0 }
        (map-get? post-influence { post-id: post-id })
      ))
      (post-time (get timestamp (unwrap-panic post-data)))
      (time-diff (if (>= current-time post-time) (- current-time post-time) u0))
      (new-impulse-count (+ (get influenced-impulses current-influence) u1))
      (new-total-motivation (+ (get total-motivation-generated current-influence) motivation))
      (new-avg-time (/ (+ (* (get average-time-to-impulse current-influence) (get influenced-impulses current-influence)) time-diff) new-impulse-count))
    )
    (map-set post-influence
      { post-id: post-id }
      {
        influenced-impulses: new-impulse-count,
        total-motivation-generated: new-total-motivation,
        average-time-to-impulse: new-avg-time
      }
    )
  )
)

;; Update global average motivation
(define-private (update-average-motivation (new-motivation uint))
  (let
    (
      (total-impulses (var-get total-rewrite-impulses))
      (current-avg (var-get average-motivation-score))
      (new-total (+ total-impulses u1))
      (new-avg (/ (+ (* current-avg total-impulses) new-motivation) new-total))
    )
    (var-set average-motivation-score new-avg)
  )
)

