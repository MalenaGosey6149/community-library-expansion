;; Resource Management Contract
;; Manages diverse library resources including books, tools, seeds, and equipment
;; with unified lending system, reservations, and inter-library sharing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-not-available (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-invalid-condition (err u106))

;; Resource status constants
(define-constant STATUS-AVAILABLE u1)
(define-constant STATUS-BORROWED u2)
(define-constant STATUS-RESERVED u3)
(define-constant STATUS-MAINTENANCE u4)
(define-constant STATUS-TRANSIT u5)

;; Resource condition constants
(define-constant CONDITION-EXCELLENT u5)
(define-constant CONDITION-GOOD u4)
(define-constant CONDITION-FAIR u3)
(define-constant CONDITION-POOR u2)
(define-constant CONDITION-DAMAGED u1)

;; Data Variables
(define-data-var resource-nonce uint u0)
(define-data-var loan-nonce uint u0)
(define-data-var reservation-nonce uint u0)

;; Data Maps
(define-map resources
  { resource-id: uint }
  {
    name: (string-ascii 100),
    category: (string-ascii 50),
    library-location: (string-ascii 100),
    status: uint,
    condition: uint,
    current-holder: (optional principal),
    total-loans: uint,
    added-by: principal,
    added-at: uint
  }
)

(define-map loans
  { loan-id: uint }
  {
    resource-id: uint,
    borrower: principal,
    borrowed-at: uint,
    due-date: uint,
    returned-at: (optional uint),
    return-condition: (optional uint)
  }
)

(define-map reservations
  { reservation-id: uint }
  {
    resource-id: uint,
    reserver: principal,
    reserved-at: uint,
    expires-at: uint,
    fulfilled: bool
  }
)

(define-map active-loans-by-user
  { user: principal, resource-id: uint }
  { loan-id: uint }
)

(define-map user-loan-count
  { user: principal }
  { count: uint }
)

;; Read-only functions
(define-read-only (get-resource (resource-id uint))
  (map-get? resources { resource-id: resource-id })
)

(define-read-only (get-loan (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-reservation (reservation-id uint))
  (map-get? reservations { reservation-id: reservation-id })
)

(define-read-only (get-user-active-loan (user principal) (resource-id uint))
  (map-get? active-loans-by-user { user: user, resource-id: resource-id })
)

(define-read-only (get-user-loan-count (user principal))
  (default-to { count: u0 } (map-get? user-loan-count { user: user }))
)

(define-read-only (is-resource-available (resource-id uint))
  (match (get-resource resource-id)
    resource (is-eq (get status resource) STATUS-AVAILABLE)
    false
  )
)

;; Public functions
(define-public (add-resource (name (string-ascii 100)) (category (string-ascii 50)) (library-location (string-ascii 100)))
  (let
    (
      (new-resource-id (+ (var-get resource-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set resources
      { resource-id: new-resource-id }
      {
        name: name,
        category: category,
        library-location: library-location,
        status: STATUS-AVAILABLE,
        condition: CONDITION-EXCELLENT,
        current-holder: none,
        total-loans: u0,
        added-by: tx-sender,
        added-at: stacks-block-height
      }
    )
    (var-set resource-nonce new-resource-id)
    (ok new-resource-id)
  )
)

(define-public (borrow-resource (resource-id uint) (loan-duration uint))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
      (new-loan-id (+ (var-get loan-nonce) u1))
      (due-date (+ stacks-block-height loan-duration))
      (user-loans (get count (get-user-loan-count tx-sender)))
    )
    (asserts! (is-eq (get status resource) STATUS-AVAILABLE) err-not-available)
    (asserts! (is-none (get current-holder resource)) err-not-available)
    
    ;; Create loan record
    (map-set loans
      { loan-id: new-loan-id }
      {
        resource-id: resource-id,
        borrower: tx-sender,
        borrowed-at: stacks-block-height,
        due-date: due-date,
        returned-at: none,
        return-condition: none
      }
    )
    
    ;; Update resource status
    (map-set resources
      { resource-id: resource-id }
      (merge resource {
        status: STATUS-BORROWED,
        current-holder: (some tx-sender),
        total-loans: (+ (get total-loans resource) u1)
      })
    )
    
    ;; Track active loan
    (map-set active-loans-by-user
      { user: tx-sender, resource-id: resource-id }
      { loan-id: new-loan-id }
    )
    
    ;; Update user loan count
    (map-set user-loan-count
      { user: tx-sender }
      { count: (+ user-loans u1) }
    )
    
    (var-set loan-nonce new-loan-id)
    (ok new-loan-id)
  )
)

(define-public (return-resource (resource-id uint) (return-condition uint))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
      (active-loan (unwrap! (get-user-active-loan tx-sender resource-id) err-not-found))
      (loan-id (get loan-id active-loan))
      (loan (unwrap! (get-loan loan-id) err-not-found))
      (user-loans (get count (get-user-loan-count tx-sender)))
    )
    (asserts! (is-eq (get borrower loan) tx-sender) err-unauthorized)
    (asserts! (is-none (get returned-at loan)) err-invalid-status)
    (asserts! (<= return-condition CONDITION-EXCELLENT) err-invalid-condition)
    (asserts! (>= return-condition CONDITION-DAMAGED) err-invalid-condition)
    
    ;; Update loan record
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        returned-at: (some stacks-block-height),
        return-condition: (some return-condition)
      })
    )
    
    ;; Update resource status
    (map-set resources
      { resource-id: resource-id }
      (merge resource {
        status: STATUS-AVAILABLE,
        current-holder: none,
        condition: return-condition
      })
    )
    
    ;; Remove active loan tracking
    (map-delete active-loans-by-user { user: tx-sender, resource-id: resource-id })
    
    ;; Update user loan count
    (map-set user-loan-count
      { user: tx-sender }
      { count: (if (> user-loans u0) (- user-loans u1) u0) }
    )
    
    (ok true)
  )
)

(define-public (reserve-resource (resource-id uint) (reservation-duration uint))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
      (new-reservation-id (+ (var-get reservation-nonce) u1))
      (expires-at (+ stacks-block-height reservation-duration))
    )
    (asserts! (is-eq (get status resource) STATUS-AVAILABLE) err-not-available)
    
    ;; Create reservation
    (map-set reservations
      { reservation-id: new-reservation-id }
      {
        resource-id: resource-id,
        reserver: tx-sender,
        reserved-at: stacks-block-height,
        expires-at: expires-at,
        fulfilled: false
      }
    )
    
    ;; Update resource status
    (map-set resources
      { resource-id: resource-id }
      (merge resource { status: STATUS-RESERVED })
    )
    
    (var-set reservation-nonce new-reservation-id)
    (ok new-reservation-id)
  )
)

(define-public (transfer-resource (resource-id uint) (destination-library (string-ascii 100)))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status resource) STATUS-AVAILABLE) err-not-available)
    
    ;; Update resource to transit status
    (map-set resources
      { resource-id: resource-id }
      (merge resource {
        status: STATUS-TRANSIT,
        library-location: destination-library
      })
    )
    
    (ok true)
  )
)

(define-public (complete-transfer (resource-id uint))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status resource) STATUS-TRANSIT) err-invalid-status)
    
    ;; Update resource to available at new location
    (map-set resources
      { resource-id: resource-id }
      (merge resource { status: STATUS-AVAILABLE })
    )
    
    (ok true)
  )
)

(define-public (update-resource-condition (resource-id uint) (new-condition uint))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-condition CONDITION-EXCELLENT) err-invalid-condition)
    (asserts! (>= new-condition CONDITION-DAMAGED) err-invalid-condition)
    
    (map-set resources
      { resource-id: resource-id }
      (merge resource { condition: new-condition })
    )
    
    (ok true)
  )
)

(define-public (set-maintenance-mode (resource-id uint) (in-maintenance bool))
  (let
    (
      (resource (unwrap! (get-resource resource-id) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set resources
      { resource-id: resource-id }
      (merge resource {
        status: (if in-maintenance STATUS-MAINTENANCE STATUS-AVAILABLE)
      })
    )
    
    (ok true)
  )
)

;; title: resource-management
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

