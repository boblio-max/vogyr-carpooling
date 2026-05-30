// app.js - CoDrive Core Platform Logic
// Handles authentication, ride matching, data persistence, and notifications using localStorage

const CoDrive = (function() {
    // === LOCAL STORAGE KEYS ===
    const KEYS = {
        USERS: 'codrive_users',
        CURRENT_USER: 'codrive_current_user',
        RIDES: 'codrive_rides',
        REQUESTS: 'codrive_requests',
        NOTIFICATIONS: 'codrive_notifications'
    };

    // === DATA INITIATION & MOCK GENERATION ===
    function init() {
        if (!localStorage.getItem(KEYS.USERS)) {
            localStorage.setItem(KEYS.USERS, JSON.stringify([]));
        }
        if (!localStorage.getItem(KEYS.RIDES)) {
            localStorage.setItem(KEYS.RIDES, JSON.stringify([]));
        }
        if (!localStorage.getItem(KEYS.REQUESTS)) {
            localStorage.setItem(KEYS.REQUESTS, JSON.stringify([]));
        }
        if (!localStorage.getItem(KEYS.NOTIFICATIONS)) {
            localStorage.setItem(KEYS.NOTIFICATIONS, JSON.stringify([]));
        }

        // Preload mock data if completely empty to make the demo immediately engaging and impressive
        preloadMockData();
    }

    // Helper to get data
    function getData(key) {
        try {
            return JSON.parse(localStorage.getItem(key)) || [];
        } catch (e) {
            console.error("Error reading localStorage key " + key, e);
            return [];
        }
    }

    // Helper to save data
    function setData(key, data) {
        localStorage.setItem(key, JSON.stringify(data));
    }

    // Preload highly detailed mock data for high-fidelity interactive experience
    function preloadMockData() {
        const users = getData(KEYS.USERS);
        const rides = getData(KEYS.RIDES);

        if (users.length === 0 && rides.length === 0) {
            const mockUsers = [
                {
                    id: 'mock_user_1',
                    fullName: 'Coach Shadley Van Schalkwyk',
                    email: 'shadow@gmail.com',
                    phone: '(206) 555-0143',
                    address: '14320 Woodinville-Duval Rd, Woodinville, WA',
                    club: 'Pacific Batting Lanes',
                    role: 'driver',
                    avatar: 'https://images.unsplash.com/photo-1544005313-94ddf0286df2?auto=format&fit=crop&q=80&w=150',
                    vehicle: { make: 'Toyota', model: 'Highlander', color: 'Silver', plate: 'PBL-COACH' },
                    preferences: { maxDistance: 10, timeFlexibility: 15 }
                },
                {
                    id: 'mock_user_2',
                    fullName: 'Nikhil Mahankali',
                    email: 'nikhil@gmail.com',
                    phone: '(425) 555-9876',
                    address: 'Bothell, WA',
                    club: 'Pacific Batting Lanes',
                    role: 'driver',
                    avatar: 'https://images.unsplash.com/photo-1506794778202-cad84cf45f1d?auto=format&fit=crop&q=80&w=150',
                    vehicle: { make: 'Tesla', model: 'Model Y', color: 'Midnight Blue', plate: 'PBL-GO' },
                    preferences: { maxDistance: 15, timeFlexibility: 30 }
                },
                {
                    id: 'mock_user_3',
                    fullName: 'Shubh Parihar',
                    email: 'shubh@gmail.com',
                    phone: '(253) 555-8812',
                    address: 'Kirkland, WA',
                    club: 'Pacific Batting Lanes',
                    role: 'driver',
                    avatar: 'https://images.unsplash.com/photo-1534528741775-53994a69daeb?auto=format&fit=crop&q=80&w=150',
                    vehicle: { make: 'Honda', model: 'Odyssey', color: 'White', plate: 'SEACRI-1' },
                    preferences: { maxDistance: 8, timeFlexibility: 10 }
                },
                {
                    id: 'mock_user_4',
                    fullName: 'Ronit Agarwal',
                    email: 'ronit@student.com',
                    phone: '(425) 555-0199',
                    address: 'Redmond, WA',
                    club: 'Pacific Batting Lanes',
                    role: 'rider',
                    avatar: 'https://images.unsplash.com/photo-1539571696357-5a69c17a67c6?auto=format&fit=crop&q=80&w=150',
                    preferences: { maxDistance: 12, timeFlexibility: 20 }
                }
            ];

            setData(KEYS.USERS, mockUsers);

            // Generate some future dates for mock rides
            const today = new Date();
            const formatDate = (daysAhead) => {
                const targetDate = new Date(today);
                targetDate.setDate(today.getDate() + daysAhead);
                return targetDate.toISOString().split('T')[0];
            };

            const mockRides = [
                {
                    id: 'mock_ride_1',
                    driverId: 'mock_user_1',
                    driverName: 'Coach Sarah Jenkins',
                    driverAvatar: mockUsers[0].avatar,
                    driverPhone: mockUsers[0].phone,
                    startLocation: 'Woodinville Town Center',
                    destination: 'Pacific Batting Lanes',
                    date: formatDate(1),
                    time: '17:30',
                    seats: 3,
                    seatsAvailable: 3,
                    club: 'Pacific Batting Lanes',
                    vehicleInfo: 'Silver Toyota Highlander (PBL-COACH)',
                    createdAt: new Date().toISOString()
                },
                {
                    id: 'mock_ride_2',
                    driverId: 'mock_user_2',
                    driverName: 'Nikhil Sharma',
                    driverAvatar: mockUsers[1].avatar,
                    driverPhone: mockUsers[1].phone,
                    startLocation: 'Bothell Park & Ride',
                    destination: 'Pacific Batting Lanes',
                    date: formatDate(2),
                    time: '16:00',
                    seats: 4,
                    seatsAvailable: 4,
                    club: 'Pacific Batting Lanes',
                    vehicleInfo: 'Midnight Blue Tesla Model Y (PBL-GO)',
                    createdAt: new Date().toISOString()
                },
                {
                    id: 'mock_ride_3',
                    driverId: 'mock_user_3',
                    driverName: 'Elena Rostova',
                    driverAvatar: mockUsers[2].avatar,
                    driverPhone: mockUsers[2].phone,
                    startLocation: 'Kirkland Waterfront',
                    destination: 'Seattle Cricket Academy Grounds',
                    date: formatDate(1),
                    time: '15:30',
                    seats: 5,
                    seatsAvailable: 5,
                    club: 'Seattle Cricket Club',
                    vehicleInfo: 'White Honda Odyssey (SEACRI-1)',
                    createdAt: new Date().toISOString()
                }
            ];

            setData(KEYS.RIDES, mockRides);
        }
    }

    // === AUTHENTICATION LOGIC ===
    function getCurrentUser() {
        try {
            return JSON.parse(localStorage.getItem(KEYS.CURRENT_USER)) || null;
        } catch (e) {
            return null;
        }
    }

    function register(fullName, email, password, role) {
        const users = getData(KEYS.USERS);
        
        // Check if user exists
        if (users.some(u => u.email.toLowerCase() === email.toLowerCase())) {
            return { success: false, message: 'An account with this email already exists.' };
        }

        const newUser = {
            id: 'user_' + Math.random().toString(36).substr(2, 9),
            fullName: fullName,
            email: email,
            password: password, // For localStorage implementation
            role: role || 'parent', // parent, teen, coach
            avatar: '',
            phone: '',
            address: '',
            club: '',
            team: '',
            vehicle: null,
            preferences: {
                maxDistance: 10,
                timeFlexibility: 15
            }
        };

        users.push(newUser);
        setData(KEYS.USERS, users);
        localStorage.setItem(KEYS.CURRENT_USER, JSON.stringify(newUser));
        return { success: true, user: newUser };
    }

    function login(email, password) {
        const users = getData(KEYS.USERS);
        const user = users.find(u => u.email.toLowerCase() === email.toLowerCase() && u.password === password);

        if (!user) {
            return { success: false, message: 'Invalid email or password.' };
        }

        localStorage.setItem(KEYS.CURRENT_USER, JSON.stringify(user));
        return { success: true, user: user };
    }

    function logout() {
        localStorage.removeItem(KEYS.CURRENT_USER);
        window.location.href = 'welcome.html';
    }

    function updateProfile(profileData) {
        const currentUser = getCurrentUser();
        if (!currentUser) return { success: false, message: 'Not authenticated.' };

        const users = getData(KEYS.USERS);
        const userIndex = users.findIndex(u => u.id === currentUser.id);

        if (userIndex === -1) return { success: false, message: 'User not found.' };

        // Update fields
        const updatedUser = { ...users[userIndex], ...profileData };
        users[userIndex] = updatedUser;

        setData(KEYS.USERS, users);
        localStorage.setItem(KEYS.CURRENT_USER, JSON.stringify(updatedUser));
        return { success: true, user: updatedUser };
    }

    // === RIDE SERVICE ===
    function offerRide(rideData) {
        const currentUser = getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to offer a ride.' };

        const rides = getData(KEYS.RIDES);
        const newRide = {
            id: 'ride_' + Math.random().toString(36).substr(2, 9),
            driverId: currentUser.id,
            driverName: currentUser.fullName,
            driverAvatar: currentUser.avatar || 'https://images.unsplash.com/photo-1535713875002-d1d0cf377fde?auto=format&fit=crop&q=80&w=150',
            driverPhone: currentUser.phone || '(555) 123-4567',
            startLocation: rideData.startLocation,
            destination: rideData.destination,
            date: rideData.date,
            time: rideData.time,
            seats: parseInt(rideData.seats),
            seatsAvailable: parseInt(rideData.seats),
            club: rideData.club || currentUser.club,
            vehicleInfo: rideData.vehicleInfo || (currentUser.vehicle ? `${currentUser.vehicle.color} ${currentUser.vehicle.make} ${currentUser.vehicle.model}` : 'Private Car'),
            createdAt: new Date().toISOString()
        };

        rides.push(newRide);
        setData(KEYS.RIDES, rides);
        
        // Add activity notification
        addNotification(currentUser.id, 'offer_created', `You posted a ride to ${newRide.destination} on ${newRide.date}.`);
        
        return { success: true, ride: newRide };
    }

    function findRides(searchParams) {
        const rides = getData(KEYS.RIDES);
        const currentUser = getCurrentUser();
        const currentUserId = currentUser ? currentUser.id : null;

        return rides.filter(ride => {
            // Don't show user's own offered rides
            if (currentUserId && ride.driverId === currentUserId) return false;

            // Date match (required)
            if (searchParams.date && ride.date !== searchParams.date) return false;

            // Destination match (case insensitive substring)
            if (searchParams.destination && !ride.destination.toLowerCase().includes(searchParams.destination.toLowerCase())) return false;

            // Academy / Club filter
            if (searchParams.club && searchParams.club !== 'Any' && !ride.club.toLowerCase().includes(searchParams.club.toLowerCase())) return false;

            // Available seats check
            if (ride.seatsAvailable <= 0) return false;

            return true;
        });
    }

    // === MATCH REQUESTS ===
    function requestRide(rideId, pickupLocation, message) {
        const currentUser = getCurrentUser();
        if (!currentUser) return { success: false, message: 'Please log in to request a ride.' };

        const rides = getData(KEYS.RIDES);
        const ride = rides.find(r => r.id === rideId);
        if (!ride) return { success: false, message: 'Ride not found.' };

        const requests = getData(KEYS.REQUESTS);
        
        // Check for duplicates
        if (requests.some(r => r.rideId === rideId && r.riderId === currentUser.id && r.status === 'pending')) {
            return { success: false, message: 'You have already requested a match for this ride.' };
        }

        const newRequest = {
            id: 'req_' + Math.random().toString(36).substr(2, 9),
            rideId: rideId,
            driverId: ride.driverId,
            riderId: currentUser.id,
            riderName: currentUser.fullName,
            riderAvatar: currentUser.avatar || 'https://images.unsplash.com/photo-1535713875002-d1d0cf377fde?auto=format&fit=crop&q=80&w=150',
            riderPhone: currentUser.phone || '(555) 000-0000',
            pickupLocation: pickupLocation,
            message: message || '',
            status: 'pending', // pending, accepted, declined
            createdAt: new Date().toISOString()
        };

        requests.push(newRequest);
        setData(KEYS.REQUESTS, requests);

        // Notify Driver
        addNotification(ride.driverId, 'match_request', `${currentUser.fullName} requested a ride to ${ride.destination} on ${ride.date}.`, newRequest.id);

        return { success: true, request: newRequest };
    }

    function acceptRequest(requestId) {
        const requests = getData(KEYS.REQUESTS);
        const requestIndex = requests.findIndex(r => r.id === requestId);
        if (requestIndex === -1) return { success: false, message: 'Request not found.' };

        const request = requests[requestIndex];
        const rides = getData(KEYS.RIDES);
        const rideIndex = rides.findIndex(r => r.id === request.rideId);

        if (rideIndex === -1) return { success: false, message: 'Associated ride not found.' };
        const ride = rides[rideIndex];

        if (ride.seatsAvailable <= 0) {
            return { success: false, message: 'No seats remaining in this ride.' };
        }

        // Deduct seat
        ride.seatsAvailable -= 1;
        rides[rideIndex] = ride;
        setData(KEYS.RIDES, rides);

        // Accept request
        request.status = 'accepted';
        requests[requestIndex] = request;
        setData(KEYS.REQUESTS, requests);

        // Notify Rider
        addNotification(request.riderId, 'match_accepted', `Your ride request with ${ride.driverName} has been accepted! You can now contact them.`, requestId);

        return { success: true, request: request };
    }

    function declineRequest(requestId) {
        const requests = getData(KEYS.REQUESTS);
        const requestIndex = requests.findIndex(r => r.id === requestId);
        if (requestIndex === -1) return { success: false, message: 'Request not found.' };

        const request = requests[requestIndex];
        request.status = 'declined';
        requests[requestIndex] = request;
        setData(KEYS.REQUESTS, requests);

        // Notify Rider
        addNotification(request.riderId, 'match_declined', `Your ride request with driver ${request.driverId} has been declined.`, requestId);

        return { success: true, request: request };
    }

    function getMyOffers() {
        const currentUser = getCurrentUser();
        if (!currentUser) return [];
        const rides = getData(KEYS.RIDES);
        return rides.filter(r => r.driverId === currentUser.id);
    }

    function getMyRequests() {
        const currentUser = getCurrentUser();
        if (!currentUser) return [];
        const requests = getData(KEYS.REQUESTS);
        const rides = getData(KEYS.RIDES);

        return requests
            .filter(r => r.riderId === currentUser.id)
            .map(req => {
                const ride = rides.find(r => r.id === req.rideId);
                return {
                    ...req,
                    rideDetails: ride || { destination: 'Unknown', date: 'N/A', time: 'N/A', driverName: 'N/A' }
                };
            });
    }

    function getIncomingRequests() {
        const currentUser = getCurrentUser();
        if (!currentUser) return [];
        const requests = getData(KEYS.REQUESTS);
        const rides = getData(KEYS.RIDES);

        return requests
            .filter(r => r.driverId === currentUser.id && r.status === 'pending')
            .map(req => {
                const ride = rides.find(r => r.id === req.rideId);
                return {
                    ...req,
                    rideDetails: ride || { destination: 'Unknown', date: 'N/A', time: 'N/A' }
                };
            });
    }

    // === NOTIFICATION SYSTEM ===
    function addNotification(userId, type, message, referenceId = null) {
        const notifications = getData(KEYS.NOTIFICATIONS);
        const newNotif = {
            id: 'notif_' + Math.random().toString(36).substr(2, 9),
            userId: userId,
            type: type, // offer_created, match_request, match_accepted, match_declined, message
            message: message,
            referenceId: referenceId,
            read: false,
            createdAt: new Date().toISOString()
        };
        notifications.unshift(newNotif); // Add to beginning
        setData(KEYS.NOTIFICATIONS, notifications);
    }

    function getNotifications() {
        const currentUser = getCurrentUser();
        if (!currentUser) return [];
        const notifications = getData(KEYS.NOTIFICATIONS);
        return notifications.filter(n => n.userId === currentUser.id);
    }

    function markNotificationsRead() {
        const currentUser = getCurrentUser();
        if (!currentUser) return;
        const notifications = getData(KEYS.NOTIFICATIONS);
        notifications.forEach(n => {
            if (n.userId === currentUser.id) n.read = true;
        });
        setData(KEYS.NOTIFICATIONS, notifications);
    }

    // === UTILITY / MATCHING ALGORITHM ===
    function findSmartMatches() {
        const currentUser = getCurrentUser();
        if (!currentUser) return [];

        const rides = getData(KEYS.RIDES);
        const requests = getData(KEYS.REQUESTS);

        // If rider: find rides that match rider's club, address or preferences
        if (currentUser.role === 'rider' || currentUser.role === 'parent') {
            return rides.filter(ride => {
                if (ride.driverId === currentUser.id) return false;
                if (ride.seatsAvailable <= 0) return false;
                
                // Matches club/academy
                const clubMatch = currentUser.club && ride.club.toLowerCase() === currentUser.club.toLowerCase();
                
                // Already requested?
                const alreadyRequested = requests.some(r => r.rideId === ride.id && r.riderId === currentUser.id);

                return (clubMatch || ride.club.toLowerCase().includes('batting lanes')) && !alreadyRequested;
            }).slice(0, 3); // Max 3 smart matches
        }

        // If driver: find pending requests that heading to the driver's club or area
        if (currentUser.role === 'driver') {
            return requests.filter(req => {
                if (req.driverId === currentUser.id) return false;
                if (req.status !== 'pending') return false;

                const riderUser = getData(KEYS.USERS).find(u => u.id === req.riderId);
                const clubMatch = riderUser && currentUser.club && riderUser.club.toLowerCase() === currentUser.club.toLowerCase();

                return clubMatch || req.pickupLocation.toLowerCase().includes('bothell') || req.pickupLocation.toLowerCase().includes('woodinville');
            }).slice(0, 3);
        }

        return [];
    }

    // Initialize the systems
    init();

    // Export public APIs
    return {
        register,
        login,
        logout,
        getCurrentUser,
        updateProfile,
        offerRide,
        findRides,
        requestRide,
        acceptRequest,
        declineRequest,
        getMyOffers,
        getMyRequests,
        getIncomingRequests,
        getNotifications,
        markNotificationsRead,
        findSmartMatches,
        getData, // To fetch arbitrary arrays
        KEYS     // Raw keys if needed
    };
})();

// Export globally for browser scripts
window.CoDrive = CoDrive;
