import sys
# from sage.all import MixedIntegerLinearProgram, ZZ
# Let us try to write a function that takes some inequalities and decides
# whether we can satisfy them all.

def can_be_pos(fn):
    print ("using Sage to solve a linear programming problem")
    lp = MixedIntegerLinearProgram(solver="InteractiveLP")
    v = lp.new_variable()
    f = open(fn,'r')
    for l in f:
        exec(l)
    f.close()
    #print(lp)
    # why can't we just write lp.set_objective(x_0) ?
    lp.set_objective(v['x_0'])
    print ("finished reading problem, checking for solvability")
    cons = lp.constraints()
    try:
        lp.solve()
    except:
        print ("problem is infeasible")
        return 0
        
    # we now know that the problem has a solution.  But we would like to
    # know that all the constraints can actually be strict inequalities.

    valpairs = lp.get_values(v)
    
    keys = [x for x in valpairs]
    # how do I know that they come out in the right order?
    keys.sort() # will break if there are more than 10
    vals = [valpairs[i] for i in keys]
    variables = [v[i] for i in keys]
    
    con_vals = [sum([c[1][1][i]*vals[c[1][0][i]] for i in range(len(c[1][1]))])-c[2] for c in cons]
    needed = [x for x in range(len(cons)) if con_vals[x] == 0]
    while len(needed) > 0:
        print ("still %d constraints not known to be strictly satisfied" % len(needed))
        c = cons[needed[0]]
        # make sure the sign in the next line is right in a bigger example
        lp.set_objective(sum([-c[1][1][i]*variables[c[1][0][i]] for i in range(len(c[1][1]))])+c[2])
        lp.solve()
        if lp.get_objective_value() == 0:
            # we can't make this one positive, so we fail
            print ("cannot make constraint %d positive while satisfying the rest" % needed[0])
            return 0
        else:
            sol_c = lp.get_values(v)
            val_c = [sol_c[i] for i in keys]
            con_vals = [sum([c[1][1][i]*val_c[c[1][0][i]] for i in range(len(c[1][1]))])-c[2] for c in cons]
            # had stupid bug in the next line
            needed = [x for x in needed if con_vals[x] == 0] 

    # we made all the constraints positive, so it works
    print ("found a point on the hemisphere lying above all the others")
    return 1
            
if __name__ == '__main__':
    val = can_be_pos(sys.argv[1])
    #print(val)
    os._exit(val)
    
#print(val)
#os._exit(val)

