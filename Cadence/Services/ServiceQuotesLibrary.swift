import Foundation

// Loading-screen lines, one list per service. Source and rights notes for the five non-Marine
// lists: "Selected Quotes" (Dec 2026), the curated cut of the merged loading-screen library.
// Veterans-who-became-runners lines sit under the service each attribution names.
// Attributions drop the research markers (◊ living or serving, † remembrance).

extension ServiceQuotesProvider {
    // MARK: - Marine Corps

    static let marineCorps: [ServiceQuote] = [
        ServiceQuote(
            "Come on, you sons of bitches! Do you want to live forever?",
            "Dan Daly, First Sergeant, USMC (1918)"
        ),
        ServiceQuote(
            "We've been looking for the enemy for some time now. We've finally found him. We're surrounded. That simplifies things.",
            "Chesty Puller, Lt. General, USMC (1950)"
        ),
        ServiceQuote(
            "Casualties many. Percentage of dead not known. Combat efficiency: we are winning.",
            "David Shoup, Colonel, USMC (1943)"
        ),
        ServiceQuote(
            "I have no one on my left and only a few on my right. I will hold.",
            "Clifton Cates, 1st Lieutenant, USMC (1918)"
        ),
        ServiceQuote(
            "Your soul may belong to Jesus, but your ass belongs to the Marines.",
            "Eugene Sledge, PFC, USMC (WWII)"
        ),
        ServiceQuote(
            "The bended knee is not a tradition of our Corps.",
            "Alexander Vandegrift, General, USMC (1946)"
        ),
        ServiceQuote(
            "I'm not a hero, by any means — I'm a Marine, that's what I am.",
            "Dakota Meyer, Sergeant, USMC, Medal of Honor (2011)"
        ),
        ServiceQuote(
            "Some people wonder all their lives if they've made a difference. The Marines don't have that problem.",
            "Ronald Reagan, President"
        ),
        ServiceQuote(
            "Gone to Florida to fight the Indians. Will be back when the war is over.",
            "Archibald Henderson, Colonel, USMC, 5th Commandant (1836)"
        ),
        ServiceQuote(
            "They have a propaganda machine that is almost equal to Stalin's.",
            "Harry Truman, President (1950)"
        ),
        ServiceQuote(
            "Be polite, be professional, but have a plan to kill everyone you meet.",
            "James Mattis, General, USMC (2003, eve of Iraq invasion)"
        ),
        ServiceQuote(
            "I am convinced that there is no smarter, handier, or more adaptable body of troops in the world.",
            "Sir Winston Churchill, Prime Minister, United Kingdom"
        ),
        ServiceQuote(
            "Panic sweeps my men when they are facing the American Marines.",
            "Captured North Korean Major, Korean War"
        ),
    ]

    // MARK: - Army

    static let army: [ServiceQuote] = [
        // Physical toughness
        ServiceQuote(
            "...his refusal to be stopped despite numerous severe wounds, saved the lives of at least eight men.",
            "MSG Roy P. Benavidez, Medal of Honor citation"
        ),
        ServiceQuote(
            "Again and again, he continues to go back, soaked in fuel, on fire, with no regard for his own safety to get everybody out.",
            "Col. Jimmy Hathaway, on SFC Alwyn Cashe"
        ),
        // Fit, agile, ready
        ServiceQuote(
            "I will keep my mind and body clean, alert and strong...",
            "The Special Forces Creed"
        ),
        ServiceQuote(
            "A pint of sweat will save a gallon of blood.",
            "Gen. George S. Patton Jr., letter, 3 Mar 1944"
        ),
        ServiceQuote(
            #"Volens et Potens ("Willing and Able")"#,
            "Motto, 7th Infantry Regiment"
        ),
        // Metaphor
        ServiceQuote(
            "Brave Rifles! Veterans! You have been baptized in fire and blood and have come out steel!",
            "Gen. Winfield Scott to the Mounted Riflemen, 1847"
        ),
        ServiceQuote(
            "There's always one more thing you can do to influence any situation in your favor. And after that, there's one more thing.",
            "LTG Hal Moore"
        ),
        // Community
        ServiceQuote(
            "No mission too difficult! No sacrifice too great! Duty First!",
            #"1st Infantry Division "long motto call""#
        ),
        ServiceQuote(
            "I will lead by example, never requiring a Soldier to attempt any task I would not do myself.",
            "The Drill Sergeant Creed"
        ),
        // Creeds
        ServiceQuote(
            "I will always place the mission first. I will never accept defeat. I will never quit. I will never leave a fallen comrade.",
            "The Warrior Ethos, Soldier's Creed"
        ),
        ServiceQuote(
            "I am relentless. I am always there, now and forever. I AM THE INFANTRY! FOLLOW ME!",
            "The Infantryman's Creed"
        ),
        // Legends
        ServiceQuote(
            "Pfc. Doss refused to seek cover and remained in the fire-swept area with the many stricken, carrying them 1 by 1 to the edge of the escarpment...",
            "PFC Desmond Doss, Medal of Honor citation"
        ),
        ServiceQuote(
            "Staff Sergeant Giunta, repeatedly and without hesitation, you charged forward through extreme enemy fire, embodying the warrior ethos that says, 'I will never leave a fallen comrade.'",
            "President Obama to SSG Salvatore Giunta, 173rd Airborne"
        ),
        // Everyday servicemembers
        ServiceQuote(
            "If someone is in need, you step in and help them out. That's how I live each day.",
            "SFC Mario King, IT NCO, Human Resources Command, Soldier's Medal"
        ),
        ServiceQuote(
            "I never expected them to carry my bags. I can carry my own weight.",
            "Spc. Monica Lin Brown, combat medic, Afghanistan veteran, second woman since WWII to receive the Silver Star"
        ),
        ServiceQuote(
            "Private First Class Brown threw her own body over the casualties to shield them",
            "From the Silver Star citation of PFC Monica Lin Brown"
        ),
        ServiceQuote(
            "You know, it's just something that happened one day, and I was trained to do what I did, and I did it.",
            "Sgt. Leigh Ann Hester, MP, Silver Star"
        ),
        // Completed from army.mil, "Army cook earns Bronze Star" (Dec 2010).
        ServiceQuote(
            "Even though I'm a cook, I know that I'm a Soldier first and as a Soldier we are mentally prepared for any situation or circumstance.",
            "Sgt. Javier Rodriguez-Torres, cook, 10th Special Forces Group support, Bronze Star"
        ),
        // Archival voices
        ServiceQuote(
            "I am tired—in fact I never was so tired in my life. But Hurrah! 'It is all for the Union.'",
            "Elisha Hunt Rhodes, 2nd Rhode Island Infantry, diary, July 1863"
        ),
        ServiceQuote(
            "We have learned a great deal about our American soldier and the stuff he is made of.",
            "2nd Lt. Frances Slanger, Army Nurse Corps, 1944"
        ),
        ServiceQuote(
            "Don't look back when you have made a decision. You cannot change the past, and looking back only impedes forward movement.",
            "Lt. Col. Charity Adams Earley, commander, 6888th Battalion"
        ),
        // Veterans who became runners
        ServiceQuote(
            "Fitness can't be stored. It must be earned over and over, indefinitely.",
            #"Ted Corbitt, U.S. Army (WWII), "father of American long distance running""#
        ),
        ServiceQuote(
            "If you have a body, you are an athlete.",
            "Bill Bowerman, U.S. Army, 10th Mountain Division (WWII), Bronze Star"
        ),
        ServiceQuote(
            "The real purpose of running isn't to win a race, but to test the limits of the human heart",
            "Bill Bowerman, U.S. Army, 10th Mountain Division"
        ),
        ServiceQuote(
            "You don't stop exercising when you get old; you get old when you stop exercising.",
            "Dr. Kenneth H. Cooper, U.S. Army and U.S. Air Force flight surgeon, creator of the 12-minute test"
        ),
        ServiceQuote(
            "52 days after I lost my leg, I took my first steps on a prosthetic limb.",
            "1st Lt. Melissa Stockwell, U.S. Army Transportation Corps, Bronze Star and Purple Heart"
        ),
    ]

    // MARK: - Navy

    static let navy: [ServiceQuote] = [
        // Physical toughness
        ServiceQuote(
            "…unhesitatingly braved the difficulties and hazards of darkness to direct rescue operations, swimming many hours to secure aid and food…",
            "LT(jg) John F. Kennedy, PT-109, Navy and Marine Corps Medal citation"
        ),
        ServiceQuote(
            "Severely wounded, Lt. Murphy returned to his cover position with his men and continued the battle.",
            "LT Michael P. Murphy, SEAL, Navy account"
        ),
        ServiceQuote(
            "swam with him until they were out of range of fire, and continued to swim for two hours",
            "EN2 Michael Thornton, rescuing Lt. Thomas Norris"
        ),
        // Fit, agile, ready
        ServiceQuote(
            "…readiness is a mindset, that maintaining craft, skills, and self at peak condition is not optional—it's essential.",
            "Naval Special Warfare, on the SWCC Creed's 20th anniversary"
        ),
        // Metaphor
        ServiceQuote(
            "It's not a sin to get knocked down; it's a sin to stay down.",
            "MCPO Carl Brashear, Master Diver"
        ),
        // Legends
        ServiceQuote(
            "led his seven-man reconnaissance team onto the snow-covered, 10,000 foot mountaintop known as Takur Ghar",
            "Master Chief SO Britt Slabinski, Medal of Honor"
        ),
        // Everyday servicemembers
        ServiceQuote(
            "tied a line to himself and swam for more than two hours without rest in an attempt to tow the raft.",
            "Mess Attendant Charles Jackson French, USS Gregory, Navy and Marine Corps Medal citation (2022)"
        ),
        ServiceQuote(
            "He made numerous trips into the destroyed Chief Petty Officers' Mess to rescue injured and trapped personnel.",
            "DC1(SW) Ernesto Garcia, USS Cole, Navy and Marine Corps Commendation Medal citation"
        ),
        // Archival voices
        ServiceQuote(
            "We were the forerunners. What we did or did not do determined whether the program expanded or failed.",
            "William Sylvester White, one of the Golden Thirteen",
            context: "In January 1944, 16 Black enlisted men began a compressed officer course at Great Lakes. All 16 passed, and 13 were commissioned."
        ),
        // Veterans who became runners
        ServiceQuote(
            "Running and walking are two modes of exercise that anyone can do.",
            "Jeff Galloway, U.S. Navy, 1972 Olympian"
        ),
        ServiceQuote(
            "The athlete must accept pain—not only accept it, but look for it, live with it, learn not to fear it.",
            "Dr. George Sheehan, U.S. Navy (WWII)"
        ),
    ]

    // MARK: - Air Force

    static let airForce: [ServiceQuote] = [
        // Physical toughness
        ServiceQuote(
            "Capt. Sijan ejected from his disabled aircraft and successfully evaded capture for more than 6 weeks.",
            "Capt. Lance Sijan, F-4 pilot, Medal of Honor citation"
        ),
        // Fit, agile, ready
        ServiceQuote(
            "I am prepared, I am adaptable, and I thrive in adversity.",
            "The SERE Specialist Creed"
        ),
        ServiceQuote(
            "The strong will stand, the weak will fall by the wayside.",
            "TACP motto / battle cry"
        ),
        ServiceQuote(
            "You don't stop exercising when you get old; you get old when you stop exercising.",
            "Dr. Kenneth H. Cooper, Lt. Col., USAF (ret.), creator of the 12-minute test"
        ),
        // Metaphor
        ServiceQuote(
            "I think it is love of that blue vault of sky that becomes your playground if, and only if, you are a fighter pilot.",
            "Brig. Gen. Robin Olds, Fighter Pilot (2010)"
        ),
        // Community: PJ, CCT, JTAC, SERE
        ServiceQuote(
            "I thought — I have three minutes before I'm going to die. I've got to do something big.",
            "SSgt Robert Gutierrez Jr., Combat Control/JTAC, Air Force Cross"
        ),
        ServiceQuote(
            "The legacy of pararescue is giving… Our motto, 'that others may live,' rings true in our specialty.",
            "A pararescueman (Fisk), 2016 Pararescue Reunion"
        ),
        ServiceQuote(
            "Your mind has to push aside all the chaos and focus on the task at hand.",
            "A pararescue instructor (Cervantes)"
        ),
        ServiceQuote(
            "I will find a path, or make one.",
            "A SERE specialist's life motto"
        ),
        // Legends
        ServiceQuote(
            "…he ignored all concern for his personal safety to cross a 45 meter-wide open area blanketed with intense fire…",
            "TSgt Tim Wilkinson, Air Force Cross citation"
        ),
        ServiceQuote(
            "I could have been a teacher. I could have been a doctor or a lawyer, if I wanted to, but I didn't – I wanted to be a pilot.",
            "Gen. Benjamin O. Davis Jr., Tuskegee Airmen commander"
        ),
        ServiceQuote(
            "You do what you can for as long as you can, and when you finally can't, you do the next best thing. You back up but you don't give up.",
            "Brig. Gen. Chuck Yeager"
        ),
        // Everyday servicemembers
        ServiceQuote(
            "I remember looking down, looking at my feet and his feet, and I'm just focused on trying to keep moving forward.",
            "MSgt Christopher Ishler, maintenance section chief, 305th Maintenance Squadron, Airman's Medal"
        ),
        ServiceQuote(
            "What got me through was focusing on the next thing.",
            "TSgt Michael Danylec, EOD technician"
        ),
        ServiceQuote(
            "A day will come in combat when the job of getting home is up to the radio operator.",
            "A radio-school instructor's saying, as Woody Vosler heard it in training"
        ),
        ServiceQuote(
            "I understood if it wasn't for that guy taking care of this airplane, I wouldn't be up here flying … it was a team concept.",
            "Col. Charles McGee, Tuskegee Airman, on his crew chief"
        ),
        ServiceQuote(
            "I will use my knowledge, skill and energy in the best interest of the persons entrusted to my care.",
            "The Flight Nurse's Creed"
        ),
        // Veterans who became runners (Cooper is listed above)
        ServiceQuote(
            "I've never thought that there was anything I couldn't overcome. You just make a decision to never give up, keep fighting back, be resolute.",
            "Capt. Louis Zamperini, U.S. Army Air Forces, Distinguished Flying Cross"
        ),
    ]

    // MARK: - Space Force

    static let spaceForce: [ServiceQuote] = [
        ServiceQuote(
            "You train for the nominal about 5% of the time.",
            "Brig. Gen. Nick Hague, USSF"
        ),
        ServiceQuote(
            "A healthy, resilient Guardian is a formidable warfighter, ready to face any challenge.",
            "CMSgt John Bentivegna, Chief Master Sergeant of the Space Force"
        ),
        ServiceQuote(
            "We're not simply maintaining a force; we're forging a competitive edge...",
            "CMSgt John Bentivegna, CMSSF"
        ),
        ServiceQuote(
            "Regular exercise isn't just about building physical strength; it's about optimizing our potential.",
            "CMSgt Jacqueline Sauvé, Space Systems Command senior enlisted leader"
        ),
        ServiceQuote(
            "It is about our commitment to mastery of ourselves, our team, of our domain.",
            "CMSgt Roger Towberman, first Chief Master Sergeant of the Space Force"
        ),
        ServiceQuote(
            "Space is a warfighting domain, not a collection of supporting activities.",
            "Space Force Doctrine Document 1"
        ),
        ServiceQuote(
            "I couldn't afford to stop because then I would become someone else's reason to stop, rather than someone's reason to push forward. Stopping wasn't an option for me.",
            "Spc3 Desrosiers, all-source intelligence analyst, first Guardian honor graduate of BMT"
        ),
        ServiceQuote(
            "An ideal Guardian is someone who is mentally and physically strong, confident, but not complacent, and an inspiration and role model to those around them.",
            "Spc3 Desrosiers, USSF"
        ),
        ServiceQuote(
            "We become prepared by doing hard things.",
            "1st Lt. Nickolas Violissi, engagement team commander, 3rd Space Operations Squadron"
        ),
    ]

    // MARK: - Coast Guard

    static let coastGuard: [ServiceQuote] = [
        // Physical toughness
        ServiceQuote(
            "Despite 40-to-55 knot winds, rain, and snow showers, Petty Officer Strebe battled the seas continuously for nearly an hour.",
            "ASM3 Gary L. Strebe, rescue swimmer, Distinguished Flying Cross citation"
        ),
        ServiceQuote(
            "He fought the fearsome, storm driven seas despite suffering extreme fatigue and nausea from saltwater ingestion.",
            "Rescue swimmer Eveson, Distinguished Flying Cross citation"
        ),
        // Fit, agile, ready
        ServiceQuote(
            "Readiness starts with the physical and mental readiness of every Coast Guard man and woman.",
            "Acting Commandant Kevin Lunday and MCPOCG Phil Waldron"
        ),
        ServiceQuote(
            "If we only need 15 minutes, I'll get out there and get it done. I can do 15 more minutes.",
            "AST1 Willard Milam, rescue swimmer"
        ),
        ServiceQuote(
            "We need dedicated members who are willing and also possess the ability to endure the training.",
            "CWO Patrick Brown, surfman recruiting"
        ),
        // Community
        ServiceQuote(
            "Surfmen are made, not born.",
            "Coverage of the Surfman No. 611 pinning, Dec 2024"
        ),
        ServiceQuote(
            "Go to New Orleans and do whatever you can to help!",
            "An order recalled by a Coast Guard aviator, Hurricane Katrina, 2005"
        ),
        // Legends
        ServiceQuote(
            "Hell, yeah!",
            "SM1c Douglas Munro",
            context: "Guadalcanal, 1942. Asked if his crew was ready to go back for the Marines, as Ray Evans recalled."
        ),
        ServiceQuote(
            "Down the steep bank into the very jaws of death three times he descended, and each time dragged away a helpless man.",
            "Surfman Rasmus Midgett, U.S. Life-Saving Service"
        ),
        ServiceQuote(
            "After several unsuccessful hoist attempts in the 70 knots winds, Petty Officer Tunks voluntarily deployed into the frigid, angry seas.",
            "Rescue swimmer Tunks, Distinguished Flying Cross citation"
        ),
        // Everyday servicemembers
        ServiceQuote(
            "It's not about you or me; it's about what we can give to this world.",
            "Olivia J. Hooker, SPAR yeoman, first Black woman on active duty in the Coast Guard"
        ),
        ServiceQuote(
            "though pounded by the turbulent surf, maintained visual contact with the victims...",
            "BM3 Mark Henry Forster, coxswain, Coast Guard Medal citation"
        ),
        ServiceQuote(
            "Although disappearing completely beneath the breaking surf every 8 to 10 seconds, Petty Officer DEWEY and his companion kept the exhausted survivors afloat",
            "Petty Officer Dewey, SARWET aircrewman, Coast Guard Medal citation"
        ),
        ServiceQuote(
            "On D-Day, Coast Guard Rescue Flotilla One pulled 484 people from the water off Omaha, Utah, Gold, Juno, and Sword.",
            "U.S. Coast Guard, 6 June 1944",
            isStoryLine: true
        ),
    ]
}
