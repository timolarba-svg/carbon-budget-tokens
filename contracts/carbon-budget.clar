;; Carbon Budget Tokens - Personal Carbon Allowance Management System
;; A decentralized platform for tracking, trading, and managing personal carbon emission budgets

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-order-not-found (err u105))
(define-constant err-cannot-buy-own-order (err u106))
(define-constant err-order-insufficient-tokens (err u107))
(define-constant err-invalid-price (err u108))
(define-constant err-transfer-failed (err u109))
(define-constant err-already-claimed (err u110))
(define-constant err-invalid-emission (err u111))

;; Annual carbon budget per person (in kg CO2 equivalent, scaled by 1000)
(define-constant annual-budget u10000000) ;; 10,000 kg = 10 tons

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-emissions uint u0)
(define-data-var total-tokens-issued uint u0)
(define-data-var order-nonce uint u0)

;; Data Maps

;; User registration and budget tracking
(define-map users
  principal
  {
    registered: bool,
    balance: uint,
    total-emissions: uint,
    last-claim-year: uint,
    join-block: uint
  }
)

;; Emission records for audit trail
(define-map emission-logs
  { user: principal, log-id: uint }
  {
    amount: uint,
    category: (string-ascii 50),
    timestamp: uint,
    description: (string-ascii 200)
  }
)

;; User emission log counter
(define-map user-emission-count
  principal
  uint
)

;; Trading orders for carbon tokens
(define-map sell-orders
  uint
  {
    seller: principal,
    amount: uint,
    price-per-token: uint,
    active: bool,
    created-at: uint
  }
)

;; Read-only Functions

;; Get user information
(define-read-only (get-user-info (user principal))
  (map-get? users user)
)

;; Get user balance
(define-read-only (get-balance (user principal))
  (match (map-get? users user)
    user-data (ok (get balance user-data))
    (err err-not-registered)
  )
)

;; Get user total emissions
(define-read-only (get-user-emissions (user principal))
  (match (map-get? users user)
    user-data (ok (get total-emissions user-data))
    (err err-not-registered)
  )
)

;; Get emission log entry
(define-read-only (get-emission-log (user principal) (log-id uint))
  (map-get? emission-logs { user: user, log-id: log-id })
)

;; Get user emission log count
(define-read-only (get-emission-log-count (user principal))
  (default-to u0 (map-get? user-emission-count user))
)

;; Get sell order details
(define-read-only (get-sell-order (order-id uint))
  (map-get? sell-orders order-id)
)

;; Check if user is registered
(define-read-only (is-registered (user principal))
  (match (map-get? users user)
    user-data (get registered user-data)
    false
  )
)

;; Get total statistics
(define-read-only (get-total-users)
  (ok (var-get total-users))
)

(define-read-only (get-total-emissions)
  (ok (var-get total-emissions))
)

(define-read-only (get-total-tokens-issued)
  (ok (var-get total-tokens-issued))
)

;; Calculate user's carbon budget status (surplus or deficit)
(define-read-only (get-budget-status (user principal))
  (match (map-get? users user)
    user-data
      (let
        (
          (balance (get balance user-data))
          (emissions (get total-emissions user-data))
        )
        (ok { balance: balance, emissions: emissions, status: (if (>= balance emissions) "surplus" "deficit") })
      )
    (err err-not-registered)
  )
)

;; Public Functions

;; Register a new user in the system
(define-public (register)
  (let
    (
      (caller tx-sender)
      (existing-user (map-get? users caller))
    )
    (asserts! (is-none existing-user) err-already-registered)
    (map-set users caller
      {
        registered: true,
        balance: u0,
        total-emissions: u0,
        last-claim-year: u0,
        join-block: stacks-block-height
      }
    )
    (var-set total-users (+ (var-get total-users) u1))
    (ok true)
  )
)

;; Claim annual carbon budget allocation
(define-public (claim-annual-budget)
  (let
    (
      (caller tx-sender)
      (current-year (/ stacks-block-height u52560))
      (user-data (unwrap! (map-get? users caller) err-not-registered))
      (last-claim (get last-claim-year user-data))
    )
    (asserts! (> current-year last-claim) err-already-claimed)
    (map-set users caller
      (merge user-data
        {
          balance: (+ (get balance user-data) annual-budget),
          last-claim-year: current-year
        }
      )
    )
    (var-set total-tokens-issued (+ (var-get total-tokens-issued) annual-budget))
    (ok annual-budget)
  )
)

;; Log an emission event and deduct from balance
(define-public (log-emission (amount uint) (category (string-ascii 50)) (description (string-ascii 200)))
  (let
    (
      (caller tx-sender)
      (user-data (unwrap! (map-get? users caller) err-not-registered))
      (current-balance (get balance user-data))
      (current-emissions (get total-emissions user-data))
      (log-count (default-to u0 (map-get? user-emission-count caller)))
    )
    (asserts! (> amount u0) err-invalid-emission)
    (asserts! (>= current-balance amount) err-insufficient-balance)
    
    ;; Update user data
    (map-set users caller
      (merge user-data
        {
          balance: (- current-balance amount),
          total-emissions: (+ current-emissions amount)
        }
      )
    )
    
    ;; Store emission log
    (map-set emission-logs
      { user: caller, log-id: log-count }
      {
        amount: amount,
        category: category,
        timestamp: stacks-block-height,
        description: description
      }
    )
    
    ;; Update log count
    (map-set user-emission-count caller (+ log-count u1))
    
    ;; Update global emissions
    (var-set total-emissions (+ (var-get total-emissions) amount))
    
    (ok true)
  )
)

;; Transfer tokens to another user
(define-public (transfer (amount uint) (recipient principal))
  (let
    (
      (caller tx-sender)
      (sender-data (unwrap! (map-get? users caller) err-not-registered))
      (recipient-data (unwrap! (map-get? users recipient) err-not-registered))
      (sender-balance (get balance sender-data))
      (recipient-balance (get balance recipient-data))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= sender-balance amount) err-insufficient-balance)
    
    ;; Update sender balance
    (map-set users caller
      (merge sender-data { balance: (- sender-balance amount) })
    )
    
    ;; Update recipient balance
    (map-set users recipient
      (merge recipient-data { balance: (+ recipient-balance amount) })
    )
    
    (ok true)
  )
)

;; Create a sell order for carbon tokens
(define-public (create-sell-order (amount uint) (price-per-token uint))
  (let
    (
      (caller tx-sender)
      (user-data (unwrap! (map-get? users caller) err-not-registered))
      (current-balance (get balance user-data))
      (order-id (var-get order-nonce))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (> price-per-token u0) err-invalid-price)
    (asserts! (>= current-balance amount) err-insufficient-balance)
    
    ;; Lock tokens by deducting from balance
    (map-set users caller
      (merge user-data { balance: (- current-balance amount) })
    )
    
    ;; Create sell order
    (map-set sell-orders order-id
      {
        seller: caller,
        amount: amount,
        price-per-token: price-per-token,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    (var-set order-nonce (+ order-id u1))
    (ok order-id)
  )
)

;; Purchase tokens from a sell order
(define-public (buy-from-order (order-id uint) (token-amount uint))
  (let
    (
      (caller tx-sender)
      (order (unwrap! (map-get? sell-orders order-id) err-order-not-found))
      (seller (get seller order))
      (order-amount (get amount order))
      (price-per-token (get price-per-token order))
      (order-active (get active order))
      (buyer-data (unwrap! (map-get? users caller) err-not-registered))
      (seller-data (unwrap! (map-get? users seller) err-not-registered))
      (total-cost (* token-amount price-per-token))
    )
    (asserts! order-active err-order-not-found)
    (asserts! (not (is-eq caller seller)) err-cannot-buy-own-order)
    (asserts! (> token-amount u0) err-invalid-amount)
    (asserts! (<= token-amount order-amount) err-order-insufficient-tokens)
    
    ;; Update buyer balance (add tokens)
    (map-set users caller
      (merge buyer-data { balance: (+ (get balance buyer-data) token-amount) })
    )
    
    ;; Update order
    (if (is-eq token-amount order-amount)
      ;; Order fully filled
      (map-set sell-orders order-id (merge order { amount: u0, active: false }))
      ;; Partial fill
      (map-set sell-orders order-id (merge order { amount: (- order-amount token-amount) }))
    )
    
    (ok true)
  )
)

;; Cancel a sell order
(define-public (cancel-sell-order (order-id uint))
  (let
    (
      (caller tx-sender)
      (order (unwrap! (map-get? sell-orders order-id) err-order-not-found))
      (seller (get seller order))
      (order-amount (get amount order))
      (order-active (get active order))
      (seller-data (unwrap! (map-get? users seller) err-not-registered))
    )
    (asserts! (is-eq caller seller) err-owner-only)
    (asserts! order-active err-order-not-found)
    
    ;; Return tokens to seller
    (map-set users seller
      (merge seller-data { balance: (+ (get balance seller-data) order-amount) })
    )
    
    ;; Deactivate order
    (map-set sell-orders order-id (merge order { amount: u0, active: false }))
    
    (ok true)
  )
)

;; Admin function to allocate bonus tokens
(define-public (admin-allocate-bonus (recipient principal) (amount uint))
  (let
    (
      (recipient-data (unwrap! (map-get? users recipient) err-not-registered))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set users recipient
      (merge recipient-data { balance: (+ (get balance recipient-data) amount) })
    )
    
    (var-set total-tokens-issued (+ (var-get total-tokens-issued) amount))
    (ok true)
  )
)

;; Admin function to adjust user balance (for corrections)
(define-public (admin-adjust-balance (user principal) (new-balance uint))
  (let
    (
      (user-data (unwrap! (map-get? users user) err-not-registered))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set users user
      (merge user-data { balance: new-balance })
    )
    
    (ok true)
  )
)

;; title: carbon-budget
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

