;; Infiltration Oracle Contract
;; Processes and validates subsurface sensor data for infiltration and groundwater monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-reading (err u203))
(define-constant err-sensor-inactive (err u204))

;; Data Variables
(define-data-var sensor-counter uint u0)
(define-data-var reading-counter uint u0)
(define-data-var total-recharge-volume uint u0)

;; Data Maps
(define-map sensors
  { sensor-id: uint }
  {
    installation-id: uint,
    sensor-type: (string-ascii 50),
    operator: principal,
    status: (string-ascii 20),
    last-reading: uint,
    total-readings: uint,
    installed-at: uint
  }
)

(define-map sensor-readings
  { reading-id: uint }
  {
    sensor-id: uint,
    infiltration-rate: uint,
    groundwater-level: int,
    soil-moisture: uint,
    recharge-volume: uint,
    timestamp: uint,
    block-recorded: uint,
    verified: bool
  }
)

(define-map sensor-latest-reading
  { sensor-id: uint }
  { reading-id: uint }
)

(define-map installation-sensors
  { installation-id: uint, index: uint }
  { sensor-id: uint }
)

(define-map installation-sensor-count
  { installation-id: uint }
  { count: uint }
)

(define-map authorized-operators
  { operator: principal }
  { authorized: bool }
)

(define-map sensor-statistics
  { sensor-id: uint }
  {
    avg-infiltration-rate: uint,
    total-recharge: uint,
    max-groundwater-level: int,
    min-groundwater-level: int,
    last-updated: uint
  }
)

;; Private Functions
(define-private (is-authorized (caller principal))
  (or
    (is-eq caller contract-owner)
    (default-to false (get authorized (map-get? authorized-operators { operator: caller })))
  )
)

(define-private (validate-reading
    (infiltration-rate uint)
    (soil-moisture uint)
    (recharge-volume uint)
  )
  (and
    (<= infiltration-rate u10000)
    (<= soil-moisture u100)
    (<= recharge-volume u1000000)
  )
)

(define-private (update-sensor-stats
    (sensor-id uint)
    (infiltration-rate uint)
    (groundwater-level int)
    (recharge-volume uint)
  )
  (let
    (
      (current-stats (default-to
        {
          avg-infiltration-rate: u0,
          total-recharge: u0,
          max-groundwater-level: groundwater-level,
          min-groundwater-level: groundwater-level,
          last-updated: u0
        }
        (map-get? sensor-statistics { sensor-id: sensor-id })
      ))
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-not-found))
      (reading-count (get total-readings sensor))
      (new-avg (/ (+ (* (get avg-infiltration-rate current-stats) reading-count) infiltration-rate) (+ reading-count u1)))
    )
    (map-set sensor-statistics
      { sensor-id: sensor-id }
      {
        avg-infiltration-rate: new-avg,
        total-recharge: (+ (get total-recharge current-stats) recharge-volume),
        max-groundwater-level: (if (> groundwater-level (get max-groundwater-level current-stats))
          groundwater-level
          (get max-groundwater-level current-stats)
        ),
        min-groundwater-level: (if (< groundwater-level (get min-groundwater-level current-stats))
          groundwater-level
          (get min-groundwater-level current-stats)
        ),
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Public Functions

;; Register a new sensor
(define-public (register-sensor
    (installation-id uint)
    (sensor-type (string-ascii 50))
    (operator principal)
  )
  (let
    (
      (sensor-id (+ (var-get sensor-counter) u1))
      (current-count (default-to u0 (get count (map-get? installation-sensor-count { installation-id: installation-id }))))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set sensors
      { sensor-id: sensor-id }
      {
        installation-id: installation-id,
        sensor-type: sensor-type,
        operator: operator,
        status: "active",
        last-reading: u0,
        total-readings: u0,
        installed-at: stacks-block-height
      }
    )
    
    (map-set installation-sensors
      { installation-id: installation-id, index: current-count }
      { sensor-id: sensor-id }
    )
    
    (map-set installation-sensor-count
      { installation-id: installation-id }
      { count: (+ current-count u1) }
    )
    
    (var-set sensor-counter sensor-id)
    (ok sensor-id)
  )
)

;; Submit sensor reading
(define-public (submit-reading
    (sensor-id uint)
    (infiltration-rate uint)
    (groundwater-level int)
    (soil-moisture uint)
    (recharge-volume uint)
  )
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-not-found))
      (reading-id (+ (var-get reading-counter) u1))
    )
    (asserts! (is-eq (get operator sensor) tx-sender) err-unauthorized)
    (asserts! (is-eq (get status sensor) "active") err-sensor-inactive)
    (asserts! (validate-reading infiltration-rate soil-moisture recharge-volume) err-invalid-reading)
    
    ;; Store reading
    (map-set sensor-readings
      { reading-id: reading-id }
      {
        sensor-id: sensor-id,
        infiltration-rate: infiltration-rate,
        groundwater-level: groundwater-level,
        soil-moisture: soil-moisture,
        recharge-volume: recharge-volume,
        timestamp: stacks-block-height,
        block-recorded: stacks-block-height,
        verified: false
      }
    )
    
    ;; Update latest reading
    (map-set sensor-latest-reading
      { sensor-id: sensor-id }
      { reading-id: reading-id }
    )
    
    ;; Update sensor
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor {
        last-reading: stacks-block-height,
        total-readings: (+ (get total-readings sensor) u1)
      })
    )
    
    ;; Update statistics
    (try! (update-sensor-stats sensor-id infiltration-rate groundwater-level recharge-volume))
    
    ;; Update global recharge volume
    (var-set total-recharge-volume (+ (var-get total-recharge-volume) recharge-volume))
    (var-set reading-counter reading-id)
    
    (ok reading-id)
  )
)

;; Verify a reading
(define-public (verify-reading (reading-id uint))
  (let
    (
      (reading (unwrap! (map-get? sensor-readings { reading-id: reading-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set sensor-readings
      { reading-id: reading-id }
      (merge reading { verified: true })
    )
    (ok true)
  )
)

;; Update sensor status
(define-public (update-sensor-status (sensor-id uint) (new-status (string-ascii 20)))
  (let
    (
      (sensor (unwrap! (map-get? sensors { sensor-id: sensor-id }) err-not-found))
    )
    (asserts! (is-authorized tx-sender) err-unauthorized)
    
    (map-set sensors
      { sensor-id: sensor-id }
      (merge sensor { status: new-status })
    )
    (ok true)
  )
)

;; Authorize operator
(define-public (authorize-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-operators
      { operator: operator }
      { authorized: true }
    )
    (ok true)
  )
)

;; Revoke operator
(define-public (revoke-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-operators
      { operator: operator }
      { authorized: false }
    )
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-sensor (sensor-id uint))
  (map-get? sensors { sensor-id: sensor-id })
)

(define-read-only (get-reading (reading-id uint))
  (map-get? sensor-readings { reading-id: reading-id })
)

(define-read-only (get-latest-reading (sensor-id uint))
  (match (map-get? sensor-latest-reading { sensor-id: sensor-id })
    entry (map-get? sensor-readings { reading-id: (get reading-id entry) })
    none
  )
)

(define-read-only (get-sensor-statistics (sensor-id uint))
  (map-get? sensor-statistics { sensor-id: sensor-id })
)

(define-read-only (get-installation-sensor (installation-id uint) (index uint))
  (map-get? installation-sensors { installation-id: installation-id, index: index })
)

(define-read-only (get-installation-sensor-count (installation-id uint))
  (ok (default-to u0 (get count (map-get? installation-sensor-count { installation-id: installation-id }))))
)

(define-read-only (get-total-sensors)
  (ok (var-get sensor-counter))
)

(define-read-only (get-total-readings)
  (ok (var-get reading-counter))
)

(define-read-only (get-total-recharge-volume)
  (ok (var-get total-recharge-volume))
)

;; title: infiltration-oracle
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

