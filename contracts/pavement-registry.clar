;; Pavement Registry Contract
;; Manages registration and tracking of permeable pavement installations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-data (err u104))

;; Material type constants
(define-constant material-porous-concrete u1)
(define-constant material-permeable-asphalt u2)
(define-constant material-interlocking-pavers u3)
(define-constant material-reinforced-grass u4)
(define-constant material-gravel u5)

;; Data Variables
(define-data-var installation-counter uint u0)
(define-data-var total-area uint u0)
(define-data-var total-capacity uint u0)

;; Data Maps
(define-map installations
  { installation-id: uint }
  {
    owner: principal,
    location: (string-ascii 100),
    area-sqm: uint,
    material-type: uint,
    drainage-capacity-lph: uint,
    installation-date: uint,
    status: (string-ascii 20),
    last-updated: uint
  }
)

(define-map installation-metadata
  { installation-id: uint }
  {
    latitude: int,
    longitude: int,
    elevation: int,
    soil-type: (string-ascii 50),
    certification: (string-ascii 100)
  }
)

(define-map owner-installations
  { owner: principal, index: uint }
  { installation-id: uint }
)

(define-map owner-installation-count
  { owner: principal }
  { count: uint }
)

(define-map authorized-operators
  { installation-id: uint, operator: principal }
  { authorized: bool }
)

;; Private Functions
(define-private (validate-material-type (material uint))
  (or
    (is-eq material material-porous-concrete)
    (or
      (is-eq material material-permeable-asphalt)
      (or
        (is-eq material material-interlocking-pavers)
        (or
          (is-eq material material-reinforced-grass)
          (is-eq material material-gravel)
        )
      )
    )
  )
)

(define-private (is-installation-owner (installation-id uint) (caller principal))
  (match (map-get? installations { installation-id: installation-id })
    installation (is-eq (get owner installation) caller)
    false
  )
)

(define-private (is-authorized-operator (installation-id uint) (caller principal))
  (default-to false
    (get authorized (map-get? authorized-operators { installation-id: installation-id, operator: caller }))
  )
)

;; Public Functions

;; Register a new installation
(define-public (register-installation
    (location (string-ascii 100))
    (area-sqm uint)
    (material-type uint)
    (drainage-capacity-lph uint)
    (latitude int)
    (longitude int)
    (elevation int)
    (soil-type (string-ascii 50))
  )
  (let
    (
      (installation-id (+ (var-get installation-counter) u1))
      (current-count (default-to u0 (get count (map-get? owner-installation-count { owner: tx-sender }))))
    )
    (asserts! (validate-material-type material-type) err-invalid-data)
    (asserts! (> area-sqm u0) err-invalid-data)
    (asserts! (> drainage-capacity-lph u0) err-invalid-data)
    
    ;; Store installation data
    (map-set installations
      { installation-id: installation-id }
      {
        owner: tx-sender,
        location: location,
        area-sqm: area-sqm,
        material-type: material-type,
        drainage-capacity-lph: drainage-capacity-lph,
        installation-date: stacks-block-height,
        status: "active",
        last-updated: stacks-block-height
      }
    )
    
    ;; Store metadata
    (map-set installation-metadata
      { installation-id: installation-id }
      {
        latitude: latitude,
        longitude: longitude,
        elevation: elevation,
        soil-type: soil-type,
        certification: ""
      }
    )
    
    ;; Update owner tracking
    (map-set owner-installations
      { owner: tx-sender, index: current-count }
      { installation-id: installation-id }
    )
    
    (map-set owner-installation-count
      { owner: tx-sender }
      { count: (+ current-count u1) }
    )
    
    ;; Update global stats
    (var-set installation-counter installation-id)
    (var-set total-area (+ (var-get total-area) area-sqm))
    (var-set total-capacity (+ (var-get total-capacity) drainage-capacity-lph))
    
    (ok installation-id)
  )
)

;; Update installation status
(define-public (update-status (installation-id uint) (new-status (string-ascii 20)))
  (let
    (
      (installation (unwrap! (map-get? installations { installation-id: installation-id }) err-not-found))
    )
    (asserts! (or
      (is-installation-owner installation-id tx-sender)
      (is-authorized-operator installation-id tx-sender)
    ) err-unauthorized)
    
    (map-set installations
      { installation-id: installation-id }
      (merge installation { status: new-status, last-updated: stacks-block-height })
    )
    (ok true)
  )
)

;; Add certification
(define-public (add-certification (installation-id uint) (certification (string-ascii 100)))
  (let
    (
      (metadata (unwrap! (map-get? installation-metadata { installation-id: installation-id }) err-not-found))
    )
    (asserts! (is-installation-owner installation-id tx-sender) err-unauthorized)
    
    (map-set installation-metadata
      { installation-id: installation-id }
      (merge metadata { certification: certification })
    )
    (ok true)
  )
)

;; Authorize an operator
(define-public (authorize-operator (installation-id uint) (operator principal))
  (begin
    (asserts! (is-installation-owner installation-id tx-sender) err-unauthorized)
    (map-set authorized-operators
      { installation-id: installation-id, operator: operator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke operator authorization
(define-public (revoke-operator (installation-id uint) (operator principal))
  (begin
    (asserts! (is-installation-owner installation-id tx-sender) err-unauthorized)
    (map-set authorized-operators
      { installation-id: installation-id, operator: operator }
      { authorized: false }
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get installation details
(define-read-only (get-installation (installation-id uint))
  (map-get? installations { installation-id: installation-id })
)

;; Get installation metadata
(define-read-only (get-installation-metadata (installation-id uint))
  (map-get? installation-metadata { installation-id: installation-id })
)

;; Get total installations
(define-read-only (get-total-installations)
  (ok (var-get installation-counter))
)

;; Get total area
(define-read-only (get-total-area)
  (ok (var-get total-area))
)

;; Get total capacity
(define-read-only (get-total-capacity)
  (ok (var-get total-capacity))
)

;; Get owner installation count
(define-read-only (get-owner-installation-count (owner principal))
  (ok (default-to u0 (get count (map-get? owner-installation-count { owner: owner }))))
)

;; Get owner installation by index
(define-read-only (get-owner-installation (owner principal) (index uint))
  (map-get? owner-installations { owner: owner, index: index })
)

;; Check if operator is authorized
(define-read-only (is-operator-authorized (installation-id uint) (operator principal))
  (ok (is-authorized-operator installation-id operator))
)

;; title: pavement-registry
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

