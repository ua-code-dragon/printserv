# printserv: keep the Splash renderer (used by cups-filters for PDF jobs) but build it
# without Boost. Boost is optional for Splash, adds nothing a print server needs and its
# compilation alone needs more memory than a 4 GB build machine has.
PACKAGECONFIG[splash] = "-DENABLE_SPLASH=ON -DENABLE_BOOST=OFF,-DENABLE_SPLASH=OFF -DENABLE_BOOST=OFF,"
