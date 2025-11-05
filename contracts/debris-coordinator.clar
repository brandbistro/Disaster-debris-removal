;; Disaster Debris Removal Coordinator Contract
;; Manages debris assessment, contractor assignment, progress tracking, and payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-assignment-incomplete (err u107))

;; Data Variables
(define-data-var zone-nonce uint u0)
(define-data-var contractor-nonce uint u0)
(define-data-var assignment-nonce uint u0)
(define-data-var site-nonce uint u0)
(define-data-var payment-nonce uint u0)

;; Zone status types
(define-constant status-pending u0)
(define-constant status-assigned u1)
(define-constant status-in-progress u2)
(define-constant status-completed u3)
(define-constant status-verified u4)

;; Data Maps

;; Disaster zones requiring debris removal
(define-map zones
  { zone-id: uint }
  {
    creator: principal,
    estimated-volume: uint,
    removed-volume: uint,
    description: (string-ascii 256),
    priority: uint,
    status: uint,
    created-at: uint
  }
)

;; Registered contractors
(define-map contractors
  { contractor: principal }
  {
    name: (string-ascii 128),
    equipment-capacity: uint,
    active-assignments: uint,
    completed-assignments: uint,
    total-volume-removed: uint,
    is-verified: bool,
    registered-at: uint
  }
)

;; Contractor assignments to zones
(define-map assignments
  { assignment-id: uint }
  {
    zone-id: uint,
    contractor: principal,
    assigned-volume: uint,
    removed-volume: uint,
    payment-amount: uint,
    payment-released: uint,
    status: uint,
    assigned-at: uint,
    completed-at: uint
  }
)

;; Progress updates for assignments
(define-map progress-records
  { assignment-id: uint, record-id: uint }
  {
    volume-removed: uint,
    notes: (string-ascii 256),
    reporter: principal,
    timestamp: uint
  }
)

(define-map progress-record-count
  { assignment-id: uint }
  { count: uint }
)

;; Disposal sites
(define-map disposal-sites
  { site-id: uint }
  {
    name: (string-ascii 128),
    location: (string-ascii 256),
    total-capacity: uint,
    current-load: uint,
    is-active: bool,
    site-type: (string-ascii 64),
    created-at: uint
  }
)

;; Payment records
(define-map payments
  { payment-id: uint }
  {
    assignment-id: uint,
    contractor: principal,
    amount: uint,
    payment-type: (string-ascii 64),
    released-at: uint,
    approved-by: principal
  }
)

;; Administrator roles
(define-map administrators
  { admin: principal }
  { is-active: bool }
)

;; Initialize contract owner as admin
(map-set administrators { admin: contract-owner } { is-active: true })

;; Read-only functions

(define-read-only (get-zone (zone-id uint))
  (map-get? zones { zone-id: zone-id })
)

(define-read-only (get-contractor (contractor principal))
  (map-get? contractors { contractor: contractor })
)

(define-read-only (get-assignment (assignment-id uint))
  (map-get? assignments { assignment-id: assignment-id })
)

(define-read-only (get-disposal-site (site-id uint))
  (map-get? disposal-sites { site-id: site-id })
)

(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

(define-read-only (is-administrator (admin principal))
  (default-to false (get is-active (map-get? administrators { admin: admin })))
)

(define-read-only (get-zone-nonce)
  (var-get zone-nonce)
)

(define-read-only (get-contractor-nonce)
  (var-get contractor-nonce)
)

(define-read-only (get-assignment-nonce)
  (var-get assignment-nonce)
)

;; Private functions

(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-admin-or-owner)
  (or (is-owner) (is-administrator tx-sender))
)

;; Public functions

;; Register a new disaster zone
(define-public (register-zone (estimated-volume uint) (description (string-ascii 256)) (priority uint))
  (let
    (
      (zone-id (+ (var-get zone-nonce) u1))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    (asserts! (> estimated-volume u0) err-invalid-amount)
    
    (map-set zones
      { zone-id: zone-id }
      {
        creator: tx-sender,
        estimated-volume: estimated-volume,
        removed-volume: u0,
        description: description,
        priority: priority,
        status: status-pending,
        created-at: block-height
      }
    )
    
    (var-set zone-nonce zone-id)
    (ok zone-id)
  )
)

;; Register a contractor
(define-public (register-contractor (name (string-ascii 128)) (equipment-capacity uint))
  (let
    (
      (existing-contractor (map-get? contractors { contractor: tx-sender }))
    )
    (asserts! (is-none existing-contractor) err-already-exists)
    (asserts! (> equipment-capacity u0) err-invalid-amount)
    
    (map-set contractors
      { contractor: tx-sender }
      {
        name: name,
        equipment-capacity: equipment-capacity,
        active-assignments: u0,
        completed-assignments: u0,
        total-volume-removed: u0,
        is-verified: false,
        registered-at: block-height
      }
    )
    
    (ok true)
  )
)

;; Verify a contractor (admin only)
(define-public (verify-contractor (contractor principal))
  (let
    (
      (contractor-data (unwrap! (map-get? contractors { contractor: contractor }) err-not-found))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    
    (map-set contractors
      { contractor: contractor }
      (merge contractor-data { is-verified: true })
    )
    
    (ok true)
  )
)

;; Assign contractor to zone
(define-public (assign-contractor (zone-id uint) (contractor principal) (payment-amount uint))
  (let
    (
      (zone-data (unwrap! (map-get? zones { zone-id: zone-id }) err-not-found))
      (contractor-data (unwrap! (map-get? contractors { contractor: contractor }) err-not-found))
      (assignment-id (+ (var-get assignment-nonce) u1))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    (asserts! (get is-verified contractor-data) err-unauthorized)
    (asserts! (is-eq (get status zone-data) status-pending) err-invalid-status)
    (asserts! (> payment-amount u0) err-invalid-amount)
    
    ;; Create assignment
    (map-set assignments
      { assignment-id: assignment-id }
      {
        zone-id: zone-id,
        contractor: contractor,
        assigned-volume: (get estimated-volume zone-data),
        removed-volume: u0,
        payment-amount: payment-amount,
        payment-released: u0,
        status: status-assigned,
        assigned-at: block-height,
        completed-at: u0
      }
    )
    
    ;; Update zone status
    (map-set zones
      { zone-id: zone-id }
      (merge zone-data { status: status-assigned })
    )
    
    ;; Update contractor active assignments
    (map-set contractors
      { contractor: contractor }
      (merge contractor-data { active-assignments: (+ (get active-assignments contractor-data) u1) })
    )
    
    (var-set assignment-nonce assignment-id)
    (ok assignment-id)
  )
)

;; Update progress on an assignment
(define-public (update-progress (assignment-id uint) (volume-removed uint) (notes (string-ascii 256)))
  (let
    (
      (assignment-data (unwrap! (map-get? assignments { assignment-id: assignment-id }) err-not-found))
      (contractor-data (unwrap! (map-get? contractors { contractor: (get contractor assignment-data) }) err-not-found))
      (zone-data (unwrap! (map-get? zones { zone-id: (get zone-id assignment-data) }) err-not-found))
      (record-count (default-to u0 (get count (map-get? progress-record-count { assignment-id: assignment-id }))))
      (new-record-id (+ record-count u1))
      (new-total-removed (+ (get removed-volume assignment-data) volume-removed))
      (new-zone-removed (+ (get removed-volume zone-data) volume-removed))
    )
    (asserts! (or (is-eq tx-sender (get contractor assignment-data)) (is-admin-or-owner)) err-unauthorized)
    (asserts! (> volume-removed u0) err-invalid-amount)
    
    ;; Add progress record
    (map-set progress-records
      { assignment-id: assignment-id, record-id: new-record-id }
      {
        volume-removed: volume-removed,
        notes: notes,
        reporter: tx-sender,
        timestamp: block-height
      }
    )
    
    (map-set progress-record-count
      { assignment-id: assignment-id }
      { count: new-record-id }
    )
    
    ;; Update assignment
    (map-set assignments
      { assignment-id: assignment-id }
      (merge assignment-data {
        removed-volume: new-total-removed,
        status: status-in-progress
      })
    )
    
    ;; Update zone
    (map-set zones
      { zone-id: (get zone-id assignment-data) }
      (merge zone-data {
        removed-volume: new-zone-removed,
        status: status-in-progress
      })
    )
    
    ;; Update contractor stats
    (map-set contractors
      { contractor: (get contractor assignment-data) }
      (merge contractor-data {
        total-volume-removed: (+ (get total-volume-removed contractor-data) volume-removed)
      })
    )
    
    (ok new-record-id)
  )
)

;; Mark assignment as completed
(define-public (complete-assignment (assignment-id uint))
  (let
    (
      (assignment-data (unwrap! (map-get? assignments { assignment-id: assignment-id }) err-not-found))
      (contractor-data (unwrap! (map-get? contractors { contractor: (get contractor assignment-data) }) err-not-found))
      (zone-data (unwrap! (map-get? zones { zone-id: (get zone-id assignment-data) }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get contractor assignment-data)) (is-admin-or-owner)) err-unauthorized)
    (asserts! (is-eq (get status assignment-data) status-in-progress) err-invalid-status)
    
    ;; Update assignment
    (map-set assignments
      { assignment-id: assignment-id }
      (merge assignment-data {
        status: status-completed,
        completed-at: block-height
      })
    )
    
    ;; Update contractor
    (map-set contractors
      { contractor: (get contractor assignment-data) }
      (merge contractor-data {
        active-assignments: (- (get active-assignments contractor-data) u1),
        completed-assignments: (+ (get completed-assignments contractor-data) u1)
      })
    )
    
    ;; Check if zone is fully completed
    (if (>= (get removed-volume zone-data) (get estimated-volume zone-data))
      (map-set zones
        { zone-id: (get zone-id assignment-data) }
        (merge zone-data { status: status-completed })
      )
      true
    )
    
    (ok true)
  )
)

;; Release payment to contractor
(define-public (release-payment (assignment-id uint) (amount uint))
  (let
    (
      (assignment-data (unwrap! (map-get? assignments { assignment-id: assignment-id }) err-not-found))
      (payment-id (+ (var-get payment-nonce) u1))
      (new-payment-released (+ (get payment-released assignment-data) amount))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    (asserts! (is-eq (get status assignment-data) status-completed) err-invalid-status)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (<= new-payment-released (get payment-amount assignment-data)) err-invalid-amount)
    
    ;; Record payment
    (map-set payments
      { payment-id: payment-id }
      {
        assignment-id: assignment-id,
        contractor: (get contractor assignment-data),
        amount: amount,
        payment-type: "milestone",
        released-at: block-height,
        approved-by: tx-sender
      }
    )
    
    ;; Update assignment
    (map-set assignments
      { assignment-id: assignment-id }
      (merge assignment-data { payment-released: new-payment-released })
    )
    
    (var-set payment-nonce payment-id)
    (ok payment-id)
  )
)

;; Register disposal site
(define-public (register-disposal-site 
  (name (string-ascii 128)) 
  (location (string-ascii 256)) 
  (capacity uint)
  (site-type (string-ascii 64)))
  (let
    (
      (site-id (+ (var-get site-nonce) u1))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    (asserts! (> capacity u0) err-invalid-amount)
    
    (map-set disposal-sites
      { site-id: site-id }
      {
        name: name,
        location: location,
        total-capacity: capacity,
        current-load: u0,
        is-active: true,
        site-type: site-type,
        created-at: block-height
      }
    )
    
    (var-set site-nonce site-id)
    (ok site-id)
  )
)

;; Update disposal site load
(define-public (update-site-load (site-id uint) (additional-load uint))
  (let
    (
      (site-data (unwrap! (map-get? disposal-sites { site-id: site-id }) err-not-found))
      (new-load (+ (get current-load site-data) additional-load))
    )
    (asserts! (is-admin-or-owner) err-unauthorized)
    (asserts! (<= new-load (get total-capacity site-data)) err-invalid-amount)
    
    (map-set disposal-sites
      { site-id: site-id }
      (merge site-data { current-load: new-load })
    )
    
    (ok true)
  )
)

;; Add administrator
(define-public (add-administrator (new-admin principal))
  (begin
    (asserts! (is-owner) err-owner-only)
    (map-set administrators { admin: new-admin } { is-active: true })
    (ok true)
  )
)

;; Remove administrator
(define-public (remove-administrator (admin principal))
  (begin
    (asserts! (is-owner) err-owner-only)
    (asserts! (not (is-eq admin contract-owner)) err-unauthorized)
    (map-set administrators { admin: admin } { is-active: false })
    (ok true)
  )
)


;; title: debris-coordinator
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

