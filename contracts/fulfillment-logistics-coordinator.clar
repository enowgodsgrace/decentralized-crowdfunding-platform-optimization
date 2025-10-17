;; fulfillment-logistics-coordinator
;; Coordinate crowdfunding fulfillment and reward distribution, manage shipping logistics,
;; track delivery status, handle backer communications, and ensure timely fulfillment

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_FULFILLMENT_EXISTS (err u201))
(define-constant ERR_FULFILLMENT_NOT_FOUND (err u202))
(define-constant ERR_INVALID_PARAMETERS (err u203))
(define-constant ERR_FULFILLMENT_COMPLETE (err u204))
(define-constant ERR_INVALID_STATUS (err u205))
(define-constant ERR_INSUFFICIENT_INVENTORY (err u206))
(define-constant ERR_SHIPMENT_NOT_FOUND (err u207))
(define-constant MAX_BACKERS u10000)
(define-constant MAX_REWARDS u50000)
(define-constant MIN_PROCESSING_TIME u1)
(define-constant MAX_PROCESSING_TIME u365)
(define-constant DELIVERY_BUFFER_DAYS u7)
(define-constant COMMUNICATION_INTERVAL u7)

;; fulfillment status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_PROCESSING u1)
(define-constant STATUS_SHIPPED u2)
(define-constant STATUS_DELIVERED u3)
(define-constant STATUS_CANCELLED u4)

;; data maps and vars
(define-map fulfillment-campaigns
    { campaign-id: (string-ascii 64) }
    {
        creator: principal,
        total-backers: uint,
        total-rewards: uint,
        processed-rewards: uint,
        shipped-rewards: uint,
        delivered-rewards: uint,
        estimated-completion: uint,
        actual-completion: uint,
        fulfillment-status: uint,
        is-active: bool,
        processing-start: uint,
        last-update: uint,
        total-cost: uint,
        avg-processing-time: uint
    }
)

(define-map backer-rewards
    { campaign-id: (string-ascii 64), backer: principal }
    {
        reward-type: (string-ascii 32),
        quantity: uint,
        estimated-delivery: uint,
        actual-delivery: uint,
        shipping-address: (string-ascii 200),
        tracking-number: (string-ascii 64),
        fulfillment-status: uint,
        special-instructions: (string-ascii 100),
        cost: uint,
        last-communication: uint
    }
)

(define-map shipping-logistics
    { campaign-id: (string-ascii 64) }
    {
        primary-carrier: (string-ascii 32),
        backup-carrier: (string-ascii 32),
        warehouse-location: (string-ascii 100),
        packaging-cost: uint,
        shipping-cost: uint,
        handling-time: uint,
        delivery-zones: (list 10 (string-ascii 20)),
        carrier-performance: uint,
        route-optimization: bool
    }
)

(define-map inventory-management
    { campaign-id: (string-ascii 64), reward-type: (string-ascii 32) }
    {
        total-inventory: uint,
        reserved-inventory: uint,
        available-inventory: uint,
        pending-production: uint,
        defective-units: uint,
        reorder-threshold: uint,
        unit-cost: uint,
        supplier: (string-ascii 64)
    }
)

(define-map delivery-tracking
    { tracking-number: (string-ascii 64) }
    {
        campaign-id: (string-ascii 64),
        backer: principal,
        carrier: (string-ascii 32),
        current-location: (string-ascii 100),
        status: uint,
        estimated-delivery: uint,
        delivery-attempts: uint,
        last-update: uint,
        delivery-confirmation: bool
    }
)

(define-map communication-log
    { campaign-id: (string-ascii 64), message-id: uint }
    {
        recipient: principal,
        message-type: (string-ascii 20),
        content: (string-ascii 500),
        sent-at: uint,
        delivery-status: bool,
        response-received: bool
    }
)

(define-data-var total-fulfillments uint u0)
(define-data-var completed-fulfillments uint u0)
(define-data-var total-shipments uint u0)
(define-data-var successful-deliveries uint u0)
(define-data-var message-counter uint u0)
(define-data-var platform-commission uint u300) ;; 3%
(define-data-var auto-communication-enabled bool true)

;; private functions
(define-private (calculate-estimated-completion (total-rewards uint) (avg-processing-time uint))
    (let (
        (base-time (* total-rewards avg-processing-time))
        (complexity-factor (if (> total-rewards u1000) u2 u1))
        (buffer-time (* complexity-factor DELIVERY_BUFFER_DAYS u144))
    )
        (+ block-height base-time buffer-time)
    )
)

(define-private (calculate-shipping-cost (quantity uint) (delivery-zone (string-ascii 20)) (carrier (string-ascii 32)))
    (let (
        (base-cost (* quantity u500)) ;; base cost per item
        (zone-multiplier (get-zone-multiplier delivery-zone))
        (carrier-multiplier (get-carrier-multiplier carrier))
    )
        (/ (* base-cost zone-multiplier carrier-multiplier) u100)
    )
)

(define-private (get-zone-multiplier (zone (string-ascii 20)))
    (if (is-eq zone "domestic")
        u100
        (if (is-eq zone "international")
            u250
            u150
        )
    )
)

(define-private (get-carrier-multiplier (carrier (string-ascii 32)))
    (if (is-eq carrier "express")
        u180
        (if (is-eq carrier "standard")
            u100
            u120
        )
    )
)

(define-private (update-inventory (campaign-id (string-ascii 64)) (reward-type (string-ascii 32)) (quantity uint))
    (match (map-get? inventory-management { campaign-id: campaign-id, reward-type: reward-type })
        inventory
        (let (
            (new-reserved (+ (get reserved-inventory inventory) quantity))
            (new-available (- (get available-inventory inventory) quantity))
        )
            (if (>= (get available-inventory inventory) quantity)
                (begin
                    (map-set inventory-management
                        { campaign-id: campaign-id, reward-type: reward-type }
                        (merge inventory {
                            reserved-inventory: new-reserved,
                            available-inventory: new-available
                        })
                    )
                    (ok true)
                )
                ERR_INSUFFICIENT_INVENTORY
            )
        )
        ERR_FULFILLMENT_NOT_FOUND
    )
)

(define-private (generate-tracking-number (campaign-id (string-ascii 64)) (backer principal))
    (let (
        (block-number (mod block-height u10000000))
        (campaign-suffix (mod (len campaign-id) u1000))
    )
        (unwrap-panic (as-max-len? (concat "TRK-" (int-to-ascii (+ block-number campaign-suffix))) u64))
    )
)

(define-private (send-communication (campaign-id (string-ascii 64)) (recipient principal) (message-type (string-ascii 20)) (content (string-ascii 500)))
    (let (
        (message-id (+ (var-get message-counter) u1))
    )
        (map-set communication-log
            { campaign-id: campaign-id, message-id: message-id }
            {
                recipient: recipient,
                message-type: message-type,
                content: content,
                sent-at: block-height,
                delivery-status: true,
                response-received: false
            }
        )
        (var-set message-counter message-id)
        (ok message-id)
    )
)

(define-private (is-fulfillment-owner (campaign-id (string-ascii 64)))
    (match (map-get? fulfillment-campaigns { campaign-id: campaign-id })
        fulfillment (is-eq tx-sender (get creator fulfillment))
        false
    )
)

(define-private (calculate-delivery-performance (campaign-id (string-ascii 64)))
    (match (map-get? fulfillment-campaigns { campaign-id: campaign-id })
        fulfillment
        (let (
            (on-time-rate (if (> (get delivered-rewards fulfillment) u0)
                            (/ (* (get delivered-rewards fulfillment) u100) (get total-rewards fulfillment))
                            u0))
        )
            on-time-rate
        )
        u0
    )
)

;; public functions
(define-public (initialize-fulfillment
    (campaign-id (string-ascii 64))
    (total-backers uint)
    (total-rewards uint)
)
    (begin
        (asserts! (is-none (map-get? fulfillment-campaigns { campaign-id: campaign-id })) ERR_FULFILLMENT_EXISTS)
        (asserts! (and (> total-backers u0) (<= total-backers MAX_BACKERS)) ERR_INVALID_PARAMETERS)
        (asserts! (and (> total-rewards u0) (<= total-rewards MAX_REWARDS)) ERR_INVALID_PARAMETERS)
        
        (let (
            (estimated-completion (calculate-estimated-completion total-rewards u2))
        )
            (map-set fulfillment-campaigns
                { campaign-id: campaign-id }
                {
                    creator: tx-sender,
                    total-backers: total-backers,
                    total-rewards: total-rewards,
                    processed-rewards: u0,
                    shipped-rewards: u0,
                    delivered-rewards: u0,
                    estimated-completion: estimated-completion,
                    actual-completion: u0,
                    fulfillment-status: STATUS_PENDING,
                    is-active: true,
                    processing-start: block-height,
                    last-update: block-height,
                    total-cost: u0,
                    avg-processing-time: u2
                }
            )
            
            (map-set shipping-logistics
                { campaign-id: campaign-id }
                {
                    primary-carrier: "standard",
                    backup-carrier: "express",
                    warehouse-location: "default-warehouse",
                    packaging-cost: u200,
                    shipping-cost: u500,
                    handling-time: u2,
                    delivery-zones: (list "domestic" "international"),
                    carrier-performance: u85,
                    route-optimization: true
                }
            )
            
            (var-set total-fulfillments (+ (var-get total-fulfillments) u1))
            (ok true)
        )
    )
)

(define-public (add-backer-reward
    (campaign-id (string-ascii 64))
    (backer principal)
    (reward-type (string-ascii 32))
    (quantity uint)
    (shipping-address (string-ascii 200))
    (special-instructions (string-ascii 100))
)
    (let (
        (fulfillment-data (unwrap! (map-get? fulfillment-campaigns { campaign-id: campaign-id }) ERR_FULFILLMENT_NOT_FOUND))
        (estimated-delivery (+ block-height (* (get avg-processing-time fulfillment-data) u144)))
        (shipping-cost (calculate-shipping-cost quantity "domestic" "standard"))
    )
        (asserts! (is-fulfillment-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (get is-active fulfillment-data) ERR_FULFILLMENT_COMPLETE)
        (asserts! (> quantity u0) ERR_INVALID_PARAMETERS)
        
        (map-set backer-rewards
            { campaign-id: campaign-id, backer: backer }
            {
                reward-type: reward-type,
                quantity: quantity,
                estimated-delivery: estimated-delivery,
                actual-delivery: u0,
                shipping-address: shipping-address,
                tracking-number: "",
                fulfillment-status: STATUS_PENDING,
                special-instructions: special-instructions,
                cost: shipping-cost,
                last-communication: u0
            }
        )
        
        ;; Send confirmation communication  
        (let (
            (comm-result (if (var-get auto-communication-enabled)
                            (send-communication campaign-id backer "confirmation" "Your reward has been registered for fulfillment")
                            (ok u0)))
        )
            (ok true)
        )
    )
)

(define-public (update-inventory-levels
    (campaign-id (string-ascii 64))
    (reward-type (string-ascii 32))
    (total-inventory uint)
    (available-inventory uint)
    (unit-cost uint)
    (supplier (string-ascii 64))
)
    (begin
        (asserts! (is-fulfillment-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (>= total-inventory available-inventory) ERR_INVALID_PARAMETERS)
        
        (map-set inventory-management
            { campaign-id: campaign-id, reward-type: reward-type }
            {
                total-inventory: total-inventory,
                reserved-inventory: u0,
                available-inventory: available-inventory,
                pending-production: u0,
                defective-units: u0,
                reorder-threshold: (/ total-inventory u10),
                unit-cost: unit-cost,
                supplier: supplier
            }
        )
        (ok true)
    )
)

(define-public (process-shipment
    (campaign-id (string-ascii 64))
    (backer principal)
    (carrier (string-ascii 32))
)
    (let (
        (reward-data (unwrap! (map-get? backer-rewards { campaign-id: campaign-id, backer: backer }) ERR_FULFILLMENT_NOT_FOUND))
        (fulfillment-data (unwrap! (map-get? fulfillment-campaigns { campaign-id: campaign-id }) ERR_FULFILLMENT_NOT_FOUND))
        (tracking-number (generate-tracking-number campaign-id backer))
    )
        (asserts! (is-fulfillment-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get fulfillment-status reward-data) STATUS_PENDING) ERR_INVALID_STATUS)
        
        ;; Update inventory
        (unwrap! (update-inventory campaign-id (get reward-type reward-data) (get quantity reward-data)) (err u999))
        
        ;; Update reward status
        (map-set backer-rewards
            { campaign-id: campaign-id, backer: backer }
            (merge reward-data {
                tracking-number: tracking-number,
                fulfillment-status: STATUS_SHIPPED,
                last-communication: block-height
            })
        )
        
        ;; Update fulfillment progress
        (map-set fulfillment-campaigns
            { campaign-id: campaign-id }
            (merge fulfillment-data {
                shipped-rewards: (+ (get shipped-rewards fulfillment-data) u1),
                last-update: block-height
            })
        )
        
        ;; Create delivery tracking entry
        (map-set delivery-tracking
            { tracking-number: tracking-number }
            {
                campaign-id: campaign-id,
                backer: backer,
                carrier: carrier,
                current-location: "warehouse",
                status: STATUS_SHIPPED,
                estimated-delivery: (get estimated-delivery reward-data),
                delivery-attempts: u0,
                last-update: block-height,
                delivery-confirmation: false
            }
        )
        
        ;; Send shipping notification
        (let (
            (notification-result (send-communication campaign-id backer "shipping" (unwrap-panic (as-max-len? (concat "Your order has been shipped. Tracking: " tracking-number) u500))))
        )
            (var-set total-shipments (+ (var-get total-shipments) u1))
            (ok tracking-number)
        )
    )
)

(define-public (confirm-delivery
    (tracking-number (string-ascii 64))
    (delivery-location (string-ascii 100))
)
    (let (
        (tracking-data (unwrap! (map-get? delivery-tracking { tracking-number: tracking-number }) ERR_SHIPMENT_NOT_FOUND))
        (campaign-id (get campaign-id tracking-data))
        (backer (get backer tracking-data))
        (reward-data (unwrap! (map-get? backer-rewards { campaign-id: campaign-id, backer: backer }) ERR_FULFILLMENT_NOT_FOUND))
        (fulfillment-data (unwrap! (map-get? fulfillment-campaigns { campaign-id: campaign-id }) ERR_FULFILLMENT_NOT_FOUND))
    )
        ;; Update delivery tracking
        (map-set delivery-tracking
            { tracking-number: tracking-number }
            (merge tracking-data {
                current-location: delivery-location,
                status: STATUS_DELIVERED,
                last-update: block-height,
                delivery-confirmation: true
            })
        )
        
        ;; Update reward status
        (map-set backer-rewards
            { campaign-id: campaign-id, backer: backer }
            (merge reward-data {
                fulfillment-status: STATUS_DELIVERED,
                actual-delivery: block-height
            })
        )
        
        ;; Update fulfillment progress
        (let (
            (new-delivered (+ (get delivered-rewards fulfillment-data) u1))
            (completion-check (is-eq new-delivered (get total-rewards fulfillment-data)))
        )
            (map-set fulfillment-campaigns
                { campaign-id: campaign-id }
                (merge fulfillment-data {
                    delivered-rewards: new-delivered,
                    actual-completion: (if completion-check block-height (get actual-completion fulfillment-data)),
                    last-update: block-height
                })
            )
            
            (if completion-check
                (var-set completed-fulfillments (+ (var-get completed-fulfillments) u1))
                true
            )
        )
        
        ;; Send delivery confirmation
        (let (
            (confirmation-result (send-communication campaign-id backer "delivered" "Your reward has been successfully delivered!"))
        )
            (var-set successful-deliveries (+ (var-get successful-deliveries) u1))
            (ok true)
        )
    )
)

(define-public (update-shipping-logistics
    (campaign-id (string-ascii 64))
    (primary-carrier (string-ascii 32))
    (warehouse-location (string-ascii 100))
    (handling-time uint)
)
    (let (
        (logistics-data (unwrap! (map-get? shipping-logistics { campaign-id: campaign-id }) ERR_FULFILLMENT_NOT_FOUND))
    )
        (asserts! (is-fulfillment-owner campaign-id) ERR_UNAUTHORIZED)
        (asserts! (and (>= handling-time MIN_PROCESSING_TIME) (<= handling-time MAX_PROCESSING_TIME)) ERR_INVALID_PARAMETERS)
        
        (map-set shipping-logistics
            { campaign-id: campaign-id }
            (merge logistics-data {
                primary-carrier: primary-carrier,
                warehouse-location: warehouse-location,
                handling-time: handling-time
            })
        )
        (ok true)
    )
)

;; read-only functions
(define-read-only (get-fulfillment-details (campaign-id (string-ascii 64)))
    (map-get? fulfillment-campaigns { campaign-id: campaign-id })
)

(define-read-only (get-backer-reward-status (campaign-id (string-ascii 64)) (backer principal))
    (map-get? backer-rewards { campaign-id: campaign-id, backer: backer })
)

(define-read-only (get-shipping-logistics (campaign-id (string-ascii 64)))
    (map-get? shipping-logistics { campaign-id: campaign-id })
)

(define-read-only (get-inventory-status (campaign-id (string-ascii 64)) (reward-type (string-ascii 32)))
    (map-get? inventory-management { campaign-id: campaign-id, reward-type: reward-type })
)

(define-read-only (track-shipment (tracking-number (string-ascii 64)))
    (map-get? delivery-tracking { tracking-number: tracking-number })
)

(define-read-only (get-fulfillment-progress (campaign-id (string-ascii 64)))
    (match (map-get? fulfillment-campaigns { campaign-id: campaign-id })
        fulfillment
        (ok {
            total-rewards: (get total-rewards fulfillment),
            shipped-rewards: (get shipped-rewards fulfillment),
            delivered-rewards: (get delivered-rewards fulfillment),
            completion-percentage: (if (> (get total-rewards fulfillment) u0)
                                    (/ (* (get delivered-rewards fulfillment) u100) (get total-rewards fulfillment))
                                    u0),
            estimated-completion: (get estimated-completion fulfillment),
            on-track: (<= block-height (get estimated-completion fulfillment))
        })
        ERR_FULFILLMENT_NOT_FOUND
    )
)

(define-read-only (get-platform-fulfillment-stats)
    (ok {
        total-fulfillments: (var-get total-fulfillments),
        completed-fulfillments: (var-get completed-fulfillments),
        total-shipments: (var-get total-shipments),
        successful-deliveries: (var-get successful-deliveries),
        completion-rate: (if (> (var-get total-fulfillments) u0)
                          (/ (* (var-get completed-fulfillments) u100) (var-get total-fulfillments))
                          u0),
        delivery-success-rate: (if (> (var-get total-shipments) u0)
                                (/ (* (var-get successful-deliveries) u100) (var-get total-shipments))
                                u0)
    })
)
