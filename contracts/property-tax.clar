;; title: property-tax
;; version: 1.0.0
;; summary: Blockchain Property Tax Management System
;; description: Transparent property tax billing, payment processing, and revenue tracking

;; traits
;;

;; token definitions
;;

;; constants
;;

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPERTY-NOT-FOUND (err u101))
(define-constant ERR-PROPERTY-ALREADY-EXISTS (err u102))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u103))
(define-constant ERR-ALREADY-PAID (err u104))
(define-constant ERR-INVALID-TAX-RATE (err u105))
(define-constant ERR-INVALID-ASSESSMENT (err u106))
(define-constant ERR-PAYMENT-FAILED (err u107))
(define-constant ERR-INVALID-PERIOD (err u108))
(define-constant ERR-DISPUTE-NOT-FOUND (err u109))
(define-constant ERR-DISPUTE-RESOLVED (err u110))

;; System constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-TAX-RATE u10000)  ;; 100% in basis points
(define-constant MIN-TAX-RATE u1)      ;; 0.01% in basis points
(define-constant PENALTY-RATE u500)    ;; 5% penalty rate
(define-constant SECONDS-PER-YEAR u31536000)
(define-constant BASIS-POINTS-SCALE u10000)

;; Property types
(define-constant RESIDENTIAL "residential")
(define-constant COMMERCIAL "commercial")
(define-constant INDUSTRIAL "industrial")
(define-constant AGRICULTURAL "agricultural")

;; data vars
;;

;; System configuration
(define-data-var contract-admin principal CONTRACT-OWNER)
(define-data-var tax-assessor principal CONTRACT-OWNER)
(define-data-var current-tax-year uint u2024)
(define-data-var default-tax-rate uint u250)  ;; 2.5% in basis points
(define-data-var payment-deadline uint u365)  ;; Days after assessment
(define-data-var total-properties uint u0)
(define-data-var total-revenue uint u0)
(define-data-var system-active bool true)

;; data maps
;;

;; Property registry
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    address: (string-ascii 256),
    assessed-value: uint,
    property-type: (string-ascii 32),
    registration-block: uint,
    last-assessment-block: uint,
    active: bool
  }
)

;; Tax assessments
(define-map tax-assessments
  { property-id: uint, tax-year: uint }
  {
    assessed-value: uint,
    tax-rate: uint,
    tax-amount: uint,
    due-date: uint,
    paid: bool,
    payment-date: (optional uint),
    penalty: uint,
    assessor: principal
  }
)

;; Payment history
(define-map payment-history
  { property-id: uint, tax-year: uint }
  {
    payment-amount: uint,
    payment-date: uint,
    payment-block: uint,
    payer: principal,
    includes-penalty: bool
  }
)

;; Property ownership history
(define-map ownership-history
  { property-id: uint, transfer-id: uint }
  {
    from-owner: principal,
    to-owner: principal,
    transfer-date: uint,
    transfer-block: uint,
    sale-price: (optional uint)
  }
)

;; Assessment disputes
(define-map assessment-disputes
  { property-id: uint, tax-year: uint }
  {
    disputed-value: uint,
    current-value: uint,
    dispute-reason: (string-ascii 512),
    filed-by: principal,
    filed-date: uint,
    status: (string-ascii 32),
    resolution: (optional (string-ascii 512)),
    resolved-by: (optional principal),
    resolved-date: (optional uint)
  }
)

;; Revenue tracking
(define-map revenue-by-year
  { tax-year: uint }
  {
    total-collected: uint,
    total-assessed: uint,
    properties-paid: uint,
    properties-assessed: uint,
    collection-rate: uint
  }
)

;; Budget allocations
(define-map budget-allocations
  { tax-year: uint, category: (string-ascii 64) }
  {
    allocated-amount: uint,
    spent-amount: uint,
    description: (string-ascii 256)
  }
)

;; Property tax exemptions
(define-map tax-exemptions
  { property-id: uint }
  {
    exemption-type: (string-ascii 64),
    exemption-percentage: uint,
    valid-until: uint,
    granted-by: principal,
    reason: (string-ascii 256)
  }
)

;; public functions
;;

;; Administrative functions
(define-public (set-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (var-set contract-admin new-admin)
    (ok true)
  )
)

(define-public (set-tax-assessor (new-assessor principal))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (var-set tax-assessor new-assessor)
    (ok true)
  )
)

(define-public (set-tax-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (and (>= new-rate MIN-TAX-RATE) (<= new-rate MAX-TAX-RATE)) ERR-INVALID-TAX-RATE)
    (var-set default-tax-rate new-rate)
    (ok true)
  )
)

(define-public (set-tax-year (new-year uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-year (var-get current-tax-year)) ERR-INVALID-PERIOD)
    (var-set current-tax-year new-year)
    (ok true)
  )
)

;; Property management functions
(define-public (register-property (address (string-ascii 256)) (assessed-value uint) (property-type (string-ascii 32)))
  (let (
    (property-id (+ (var-get total-properties) u1))
  )
    (asserts! (var-get system-active) ERR-NOT-AUTHORIZED)
    (asserts! (> assessed-value u0) ERR-INVALID-ASSESSMENT)
    (asserts! (is-none (map-get? properties { property-id: property-id })) ERR-PROPERTY-ALREADY-EXISTS)
    
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        address: address,
        assessed-value: assessed-value,
        property-type: property-type,
        registration-block: stacks-block-height,
        last-assessment-block: stacks-block-height,
        active: true
      }
    )
    
    (var-set total-properties property-id)
    (ok property-id)
  )
)

(define-public (transfer-property (property-id uint) (new-owner principal) (sale-price (optional uint)))
  (let (
    (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    (current-owner (get owner property-data))
    (transfer-id u1)
  )
    (asserts! (is-eq tx-sender current-owner) ERR-NOT-AUTHORIZED)
    (asserts! (get active property-data) ERR-PROPERTY-NOT-FOUND)
    
    ;; Update property ownership
    (map-set properties
      { property-id: property-id }
      (merge property-data { owner: new-owner })
    )
    
    ;; Record ownership transfer
    (map-set ownership-history
      { property-id: property-id, transfer-id: transfer-id }
      {
        from-owner: current-owner,
        to-owner: new-owner,
        transfer-date: (unwrap-panic (get-stacks-block-info? time stacks-block-height)),
        transfer-block: stacks-block-height,
        sale-price: sale-price
      }
    )
    
    (ok true)
  )
)

;; Tax assessment functions
(define-public (assess-property-tax (property-id uint) (new-assessed-value uint) (tax-rate (optional uint)))
  (let (
    (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    (current-year (var-get current-tax-year))
    (rate (default-to (var-get default-tax-rate) tax-rate))
    (tax-amount (/ (* new-assessed-value rate) BASIS-POINTS-SCALE))
    (due-date (+ (unwrap-panic (get-stacks-block-info? time stacks-block-height)) (* (var-get payment-deadline) u86400)))
  )
    (asserts! (is-eq tx-sender (var-get tax-assessor)) ERR-NOT-AUTHORIZED)
    (asserts! (get active property-data) ERR-PROPERTY-NOT-FOUND)
    (asserts! (and (>= rate MIN-TAX-RATE) (<= rate MAX-TAX-RATE)) ERR-INVALID-TAX-RATE)
    (asserts! (> new-assessed-value u0) ERR-INVALID-ASSESSMENT)
    
    ;; Update property assessed value
    (map-set properties
      { property-id: property-id }
      (merge property-data {
        assessed-value: new-assessed-value,
        last-assessment-block: stacks-block-height
      })
    )
    
    ;; Create tax assessment
    (map-set tax-assessments
      { property-id: property-id, tax-year: current-year }
      {
        assessed-value: new-assessed-value,
        tax-rate: rate,
        tax-amount: tax-amount,
        due-date: due-date,
        paid: false,
        payment-date: none,
        penalty: u0,
        assessor: tx-sender
      }
    )
    
    (ok tax-amount)
  )
)

;; Payment processing functions
(define-public (pay-tax (property-id uint) (tax-year uint))
  (let (
    (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    (assessment (unwrap! (map-get? tax-assessments { property-id: property-id, tax-year: tax-year }) ERR-PROPERTY-NOT-FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
    (is-late (> current-time (get due-date assessment)))
    (penalty-amount (if is-late (/ (* (get tax-amount assessment) PENALTY-RATE) BASIS-POINTS-SCALE) u0))
    (total-amount (+ (get tax-amount assessment) penalty-amount))
  )
    (asserts! (get active property-data) ERR-PROPERTY-NOT-FOUND)
    (asserts! (not (get paid assessment)) ERR-ALREADY-PAID)
    
    ;; Process payment (this would integrate with STX transfer in a real implementation)
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Update assessment as paid
    (map-set tax-assessments
      { property-id: property-id, tax-year: tax-year }
      (merge assessment {
        paid: true,
        payment-date: (some current-time),
        penalty: penalty-amount
      })
    )
    
    ;; Record payment history
    (map-set payment-history
      { property-id: property-id, tax-year: tax-year }
      {
        payment-amount: total-amount,
        payment-date: current-time,
        payment-block: stacks-block-height,
        payer: tx-sender,
        includes-penalty: is-late
      }
    )
    
    ;; Update total revenue
    (var-set total-revenue (+ (var-get total-revenue) total-amount))
    
    ;; Update revenue tracking for the year
    (let (
      (yearly-revenue (default-to {
        total-collected: u0,
        total-assessed: u0,
        properties-paid: u0,
        properties-assessed: u0,
        collection-rate: u0
      } (map-get? revenue-by-year { tax-year: tax-year })))
    )
      (map-set revenue-by-year
        { tax-year: tax-year }
        (merge yearly-revenue {
          total-collected: (+ (get total-collected yearly-revenue) total-amount),
          properties-paid: (+ (get properties-paid yearly-revenue) u1)
        })
      )
    )
    
    (ok total-amount)
  )
)

;; Dispute management functions
(define-public (file-assessment-dispute 
  (property-id uint) 
  (tax-year uint) 
  (disputed-value uint) 
  (reason (string-ascii 512))
)
  (let (
    (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR-PROPERTY-NOT-FOUND))
    (assessment (unwrap! (map-get? tax-assessments { property-id: property-id, tax-year: tax-year }) ERR-PROPERTY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner property-data)) ERR-NOT-AUTHORIZED)
    (asserts! (> disputed-value u0) ERR-INVALID-ASSESSMENT)
    (asserts! (is-none (map-get? assessment-disputes { property-id: property-id, tax-year: tax-year })) ERR-DISPUTE-RESOLVED)
    
    (map-set assessment-disputes
      { property-id: property-id, tax-year: tax-year }
      {
        disputed-value: disputed-value,
        current-value: (get assessed-value assessment),
        dispute-reason: reason,
        filed-by: tx-sender,
        filed-date: (unwrap-panic (get-stacks-block-info? time stacks-block-height)),
        status: "pending",
        resolution: none,
        resolved-by: none,
        resolved-date: none
      }
    )
    
    (ok true)
  )
)

(define-public (resolve-dispute 
  (property-id uint) 
  (tax-year uint) 
  (approved bool) 
  (resolution (string-ascii 512))
)
  (let (
    (dispute (unwrap! (map-get? assessment-disputes { property-id: property-id, tax-year: tax-year }) ERR-DISPUTE-NOT-FOUND))
    (assessment (unwrap! (map-get? tax-assessments { property-id: property-id, tax-year: tax-year }) ERR-PROPERTY-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (var-get tax-assessor)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status dispute) "pending") ERR-DISPUTE-RESOLVED)
    
    ;; Update dispute status
    (map-set assessment-disputes
      { property-id: property-id, tax-year: tax-year }
      (merge dispute {
        status: (if approved "approved" "rejected"),
        resolution: (some resolution),
        resolved-by: (some tx-sender),
        resolved-date: (some (unwrap-panic (get-stacks-block-info? time stacks-block-height)))
      })
    )
    
    ;; If approved, update assessment
    (if approved
      (let (
        (new-tax-amount (/ (* (get disputed-value dispute) (get tax-rate assessment)) BASIS-POINTS-SCALE))
      )
        (map-set tax-assessments
          { property-id: property-id, tax-year: tax-year }
          (merge assessment {
            assessed-value: (get disputed-value dispute),
            tax-amount: new-tax-amount
          })
        )
        (ok new-tax-amount)
      )
      (ok (get tax-amount assessment))
    )
  )
)

;; Budget and revenue management
(define-public (allocate-budget 
  (tax-year uint) 
  (category (string-ascii 64)) 
  (amount uint) 
  (description (string-ascii 256))
)
  (begin
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-ASSESSMENT)
    
    (map-set budget-allocations
      { tax-year: tax-year, category: category }
      {
        allocated-amount: amount,
        spent-amount: u0,
        description: description
      }
    )
    
    (ok true)
  )
)

(define-public (record-expenditure 
  (tax-year uint) 
  (category (string-ascii 64)) 
  (amount uint)
)
  (let (
    (allocation (unwrap! (map-get? budget-allocations { tax-year: tax-year, category: category }) ERR-PROPERTY-NOT-FOUND))
    (new-spent (+ (get spent-amount allocation) amount))
  )
    (asserts! (is-eq tx-sender (var-get contract-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-spent (get allocated-amount allocation)) ERR-INSUFFICIENT-PAYMENT)
    
    (map-set budget-allocations
      { tax-year: tax-year, category: category }
      (merge allocation { spent-amount: new-spent })
    )
    
    (ok true)
  )
)

;; read only functions
;;

(define-read-only (get-property-info (property-id uint))
  (map-get? properties { property-id: property-id })
)

(define-read-only (get-tax-assessment (property-id uint) (tax-year uint))
  (map-get? tax-assessments { property-id: property-id, tax-year: tax-year })
)

(define-read-only (get-payment-history (property-id uint) (tax-year uint))
  (map-get? payment-history { property-id: property-id, tax-year: tax-year })
)

(define-read-only (get-ownership-history (property-id uint) (transfer-id uint))
  (map-get? ownership-history { property-id: property-id, transfer-id: transfer-id })
)

(define-read-only (get-dispute-info (property-id uint) (tax-year uint))
  (map-get? assessment-disputes { property-id: property-id, tax-year: tax-year })
)

(define-read-only (get-revenue-by-year (tax-year uint))
  (map-get? revenue-by-year { tax-year: tax-year })
)

(define-read-only (get-budget-allocation (tax-year uint) (category (string-ascii 64)))
  (map-get? budget-allocations { tax-year: tax-year, category: category })
)

(define-read-only (get-tax-exemption (property-id uint))
  (map-get? tax-exemptions { property-id: property-id })
)

(define-read-only (get-contract-info)
  {
    admin: (var-get contract-admin),
    tax-assessor: (var-get tax-assessor),
    current-tax-year: (var-get current-tax-year),
    default-tax-rate: (var-get default-tax-rate),
    total-properties: (var-get total-properties),
    total-revenue: (var-get total-revenue),
    system-active: (var-get system-active)
  }
)

(define-read-only (calculate-tax (assessed-value uint) (tax-rate (optional uint)))
  (let (
    (rate (default-to (var-get default-tax-rate) tax-rate))
  )
    (/ (* assessed-value rate) BASIS-POINTS-SCALE)
  )
)

(define-read-only (calculate-penalty (tax-amount uint) (days-late uint))
  (let (
    (penalty-per-day (/ (* tax-amount PENALTY-RATE) BASIS-POINTS-SCALE))
  )
    (* penalty-per-day days-late)
  )
)

(define-read-only (is-payment-overdue (property-id uint) (tax-year uint))
  (match (map-get? tax-assessments { property-id: property-id, tax-year: tax-year })
    assessment (let (
      (current-time (default-to u0 (get-stacks-block-info? time stacks-block-height)))
    )
      (and 
        (not (get paid assessment))
        (> current-time (get due-date assessment))
      )
    )
    false
  )
)

;; private functions
;;

(define-private (update-collection-rate (tax-year uint))
  (match (map-get? revenue-by-year { tax-year: tax-year })
    revenue-data (let (
      (collection-rate (if (> (get properties-assessed revenue-data) u0)
        (/ (* (get properties-paid revenue-data) BASIS-POINTS-SCALE) (get properties-assessed revenue-data))
        u0
      ))
    )
      (map-set revenue-by-year
        { tax-year: tax-year }
        (merge revenue-data { collection-rate: collection-rate })
      )
      collection-rate
    )
    u0
  )
)

